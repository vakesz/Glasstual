// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol
import os

/** Who a secure DCC connection is with, and whether the question about its
 certificate still matters.

 A transfer or chat hands this to the session when it starts a secure
 connection. The session reads it on the main actor whenever the verifier asks,
 so a peer that changed nickname is asked about under the name they use now. */
struct DCCPeerContext {
	/// The nickname the peer uses now.
	let nickname: @MainActor @Sendable () -> String
	/// Whether the transfer run or chat the connection belongs to is still the
	/// one running. A stopped transfer or closed chat is never asked about.
	let isCurrent: @MainActor @Sendable () -> Bool
	/// Told while the user is being asked, so a row can say what it waits on.
	let awaitingDecision: @MainActor @Sendable (Bool) -> Void
	/// Where the typed form of a question is printed: a chat's conversation, or
	/// `nil` for the console.
	let conversation: @MainActor @Sendable () -> Conversation?
	/// The file the peer is about to receive, or `nil` for anything else. It
	/// goes to whoever connects, so a recipient that shows no certificate is
	/// asked about even when none is saved for them.
	let outgoingFilename: String?

	init(
		nickname: @escaping @MainActor @Sendable () -> String,
		isCurrent: @escaping @MainActor @Sendable () -> Bool,
		awaitingDecision: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
		conversation: @escaping @MainActor @Sendable () -> Conversation? = { nil },
		outgoingFilename: String? = nil
	) {
		self.nickname = nickname
		self.isCurrent = isCurrent
		self.awaitingDecision = awaitingDecision
		self.conversation = conversation
		self.outgoingFilename = outgoingFilename
	}
}

/// What answering a DCC question by its identifier came to.
enum DCCQuestionAnswerResult: Equatable {
	case answered
	/// No question with that identifier is waiting.
	case unknown
	/// The question is waiting, but not for that kind of answer.
	case wrongAnswer
}

/** The questions about DCC connections put to the user, and the certificates
 secure peers are trusted by.

 The verifier a secure transfer or chat runs is answered here, inside the TLS
 handshake: a pinned certificate goes ahead unasked, a new or changed one is
 put to the user as a question they answer as an alert, in the conversation or
 by typing `/dcc trust`, and the
 handshake waits for that answer. Nothing moves before it, so a receiver is
 never fed bytes from a peer nobody agreed to. */
final class DCCQuestions {
	private weak var host: (any DCCQuestionHost)?
	private(set) var pending = DCCPendingDecisions()

	init(host: any DCCQuestionHost) {
		self.host = host
	}

	/// The TLS side of a secure DCC connection on this network.
	func tlsConfiguration(identity: DCCLocalIdentity, context: DCCPeerContext) -> DCCTLSConfiguration {
		DCCTLSConfiguration(
			identity: identity,
			requirePeerCertificate: host?.environment.settings.fileTransferRequiresPeerCertificate ?? true,
			verifier: DCCPeerVerifier { [weak self] certificate in
				await self?.decide(about: certificate, context: context) ?? false
			}
		)
	}

	/// This network's identity for secure connections, created the first time
	/// one is needed.
	func localIdentity() async throws -> DCCLocalIdentity {
		guard let host else { throw DCCTransferError.identityUnavailable }
		return try await host.environment.services.dccIdentities.identity(forNetwork: host.uniqueIdentifier)
	}

	/** Whether the peer of a secure connection may proceed.

	 The certificate is judged against the pins for the nickname the peer uses
	 now. A new or changed certificate is asked about, and so is a missing one
	 from a nickname that has one saved or from whoever is to receive a file; a changed one is never let through
	 without the user replacing the pin. */
	func decide(about certificate: DCCPeerCertificate?, context: DCCPeerContext) async -> Bool {
		guard let host, context.isCurrent() else { return false }
		let nickname = context.nickname()
		let network = host.uniqueIdentifier
		let caseMapping = host.supportInfo.caseMapping
		let store = host.environment.services.dccPeerCertificates
		let pins = await store.pins(network: network, nickname: nickname, caseMapping: caseMapping)
		guard context.isCurrent() else { return false }

		let verdict = DCCPeerTrust.evaluate(
			presented: certificate,
			pins: pins,
			requirePeerCertificate: host.environment.settings.fileTransferRequiresPeerCertificate
		)
		switch verdict {
		case let .pinned(pin):
			Task {
				try? await store.touch(pin.fingerprint, network: network, nickname: nickname, caseMapping: caseMapping, at: .now)
			}
			return true
		case .unidentified:
			guard context.outgoingFilename != nil else { return true }
			return await ask(about: nil, from: nickname, previous: [], context: context, on: host)
		case .certificateRequired, .weakKey:
			return false
		case .firstUse:
			guard let certificate else { return false }
			return await ask(about: certificate, from: nickname, previous: [], context: context, on: host)
		case let .changed(previous):
			guard let certificate else { return false }
			return await ask(about: certificate, from: nickname, previous: previous, context: context, on: host)
		case let .unidentifiedDespitePins(saved):
			return await ask(about: nil, from: nickname, previous: saved, context: context, on: host)
		}
	}

	/** Answers a certificate question, from its alert, its card in the
	 conversation or `/dcc trust`.

	 The first answer wins. An answer that arrives after the connection the
	 question was asked on has gone refuses every waiting handshake instead of
	 acting on the new connection. */
	@discardableResult
	func answer(_ id: String, with answer: DCCTrustAnswer) -> DCCQuestionAnswerResult {
		guard let decision = pending.decision(withID: id) else { return .unknown }
		guard case let .trust(question) = decision.question, question.acceptableAnswers.contains(answer) else { return .wrongAnswer }
		_ = pending.remove(id: id)

		var accepted = false
		if let host, isCurrent(decision, on: host) {
			noteAnswer(answer, to: question, on: host)
			accepted = answer != .reject
		}

		for waiter in question.waiters {
			waiter.awaitingDecision(false)
			waiter.continuation.resume(returning: accepted && waiter.isCurrent())
		}
		return .answered
	}

	/** Puts a chat offer to the user.

	 The answer can come after the connection that carried the offer has gone,
	 and a reconnect, perhaps to another server where somebody else holds the
	 sender's nickname, must not act on it. The question records that
	 connection, and `answer` hears whether it is still the one in use beside
	 whether the offer was accepted. `false` when too many offers wait. */
	func ask(
		aboutChat offer: DCCChatOfferQuestion,
		answer: @escaping @MainActor (_ accepted: Bool, _ isSameConnection: Bool) -> Void
	) -> Bool {
		guard let host, let id = pending.addChatOffer(
			offer, startupIdentifier: host.startupIdentifier, socketIdentifier: host.connectionIdentifier
		) else { return false }
		present(id, DirectChatPolicy.offerRequest(offer.offer, from: offer.sender, id: id), in: nil, on: host) { [weak self] response in
			guard let self, let host = self.host, let decision = pending.decision(withID: id) else { return }
			_ = pending.remove(id: id)
			answer(response == .default, isCurrent(decision, on: host))
		}
		return true
	}

	/// Refuses every handshake still waiting on the user and forgets every
	/// unanswered chat offer, for a connection that ended.
	func refuseAll() {
		for decision in pending.removeAll() {
			guard case let .trust(question) = decision.question else { continue }
			for waiter in question.waiters {
				waiter.awaitingDecision(false)
				waiter.continuation.resume(returning: false)
			}
		}
	}

	// MARK: - Answers

	/// Whether the session is still on the connection the question was asked on.
	private func isCurrent(_ decision: DCCPendingDecisions.Decision, on host: any DCCQuestionHost) -> Bool {
		host.isLoggedIn && !host.isTerminating
			&& host.startupIdentifier == decision.startupIdentifier
			&& host.connectionIdentifier == decision.socketIdentifier
	}

	/// Saves what `answer` asks to and says what it did. Only answers the
	/// question accepts reach here, so a pin is never asked of a question
	/// without a certificate.
	private func noteAnswer(_ answer: DCCTrustAnswer, to question: DCCTrustQuestion, on host: any DCCQuestionHost) {
		let nickname = question.peerNickname
		switch (answer, question.certificate) {
		case let (.remember, certificate?):
			savePin(certificate, for: nickname, replacing: false, on: host)
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTrustRemembered(nickname)))
		case let (.replace, certificate?):
			savePin(certificate, for: nickname, replacing: true, on: host)
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTrustReplaced(nickname)))
		case (.once, nil):
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTrustUnidentifiedOnce(nickname)))
		case (.once, _):
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTrustOnce(nickname)))
		case (.reject, _), (.remember, nil), (.replace, nil):
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTrustRejected(nickname)))
		}
	}

	private func savePin(
		_ certificate: DCCPeerCertificate, for nickname: String, replacing: Bool, on host: any DCCQuestionHost
	) {
		let store = host.environment.services.dccPeerCertificates
		let network = host.uniqueIdentifier
		let caseMapping = host.supportInfo.caseMapping
		let account = host.findUser(nickname)?.account
		Task { [weak host] in
			do {
				if replacing {
					try await store.replace(
						with: certificate, network: network, nickname: nickname,
						caseMapping: caseMapping, account: account, at: .now
					)
				} else {
					try await store.remember(
						certificate, network: network, nickname: nickname,
						caseMapping: caseMapping, account: account, at: .now
					)
				}
			} catch {
				DirectConnectionLog.transport.error(
					"Could not save a DCC peer certificate: \(error.localizedDescription, privacy: .public)"
				)
				host?.printDebugInformation(
					toConsole: String(localized: .IRC.dccTrustSaveFailed(nickname, error.localizedDescription))
				)
			}
		}
	}

	// MARK: - Asking

	/// Holds the handshake until the user answers. The host is kept for as long
	/// as it waits, so a teardown is always there to refuse it.
	private func ask(
		about certificate: DCCPeerCertificate?,
		from nickname: String,
		previous: [DCCPeerPin],
		context: DCCPeerContext,
		on host: any DCCQuestionHost
	) async -> Bool {
		guard host.isLoggedIn, !host.isTerminating, !Task.isCancelled else { return false }
		let waiterID = UUID()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				let waiter = DCCTrustWaiter(
					id: waiterID,
					continuation: continuation,
					isCurrent: context.isCurrent,
					awaitingDecision: context.awaitingDecision
				)
				let admission = pending.addTrustWaiter(
					waiter,
					peerNickname: nickname,
					peerKey: host.casefoldNickname(nickname),
					certificate: certificate,
					previous: previous,
					startupIdentifier: host.startupIdentifier,
					socketIdentifier: host.connectionIdentifier,
					casefold: { host.casefoldNickname($0) }
				)
				switch admission {
				case let .asked(id):
					context.awaitingDecision(true)
					presentTrustQuestion(id, certificate: certificate, from: nickname, previous: previous,
					                     context: context, on: host)
				case .joined:
					context.awaitingDecision(true)
				case .refused:
					host.printDebugInformation(toConsole: String(localized: .IRC.dccTooManyQuestions(nickname)))
					continuation.resume(returning: false)
				}
			}
		} onCancel: {
			Task { @MainActor [weak self] in
				self?.withdrawWaiter(waiterID)
			}
		}
	}

	/// Lets a handshake that ended stop waiting. Its question goes when nobody
	/// else waits on it, with a line saying so.
	private func withdrawWaiter(_ waiterID: UUID) {
		guard let (waiter, emptied) = pending.removeWaiter(waiterID) else { return }
		waiter.awaitingDecision(false)
		waiter.continuation.resume(returning: false)
		if let emptied {
			host?.printDebugInformation(toConsole: String(localized: .IRC.dccQuestionNoLongerNeeded(emptied.id)))
		}
	}

	private func presentTrustQuestion(
		_ id: String,
		certificate: DCCPeerCertificate?,
		from nickname: String,
		previous: [DCCPeerPin],
		context: DCCPeerContext,
		on host: any DCCQuestionHost
	) {
		let request: AlertRequest
		let kind: DCCTrustQuestion.Kind
		switch (certificate?.fingerprint, previous.first) {
		case let (fingerprint?, saved?):
			request = DCCTrustRequests.changedCertificate(id, peer: nickname, saved: saved, presented: fingerprint)
			kind = .changed
		case let (fingerprint?, nil):
			request = DCCTrustRequests.firstUse(id, peer: nickname, network: host.name, fingerprint: fingerprint)
			kind = .firstUse
		case let (nil, saved?):
			request = DCCTrustRequests.unidentifiedPeer(id, peer: nickname, saved: saved)
			kind = .unidentified
		case (nil, nil):
			request = DCCTrustRequests.unidentifiedRecipient(
				id, peer: nickname, filename: context.outgoingFilename ?? ""
			)
			kind = .unidentified
		}
		present(id, request, in: context.conversation(), on: host) { [weak self] response in
			self?.answer(id, with: DCCTrustRequests.answer(for: response, kind: kind))
		}
	}

	/** Puts a DCC question to the user and answers it with what they chose.

	 The question appears as an alert or in the conversation, and `/dcc trust`,
	 `/dcc accept` and `/dcc decline` answer it by its identifier. Taking the
	 question out of the table withdraws it. */
	private func present(
		_ id: String,
		_ request: AlertRequest,
		in conversation: Conversation?,
		on host: any DCCQuestionHost,
		answer: @escaping @MainActor (AlertResponse) -> Void
	) {
		guard let prompts = host.environment.services.prompts else { return }
		let scope = host.promptScope(
			in: conversation, boundToConnection: true, origin: .conversation, revealsMainWindow: false
		)
		let task = Task { [weak prompts] in
			guard let prompts else { return }
			let response = await prompts.ask(request, about: scope).response
			guard !Task.isCancelled else { return }
			answer(response)
		}
		pending.attachPrompt(task, toDecisionWithID: id)
	}
}
