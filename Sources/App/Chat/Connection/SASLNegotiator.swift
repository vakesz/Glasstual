// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/* Portions of the SASL implementation originated in Colloquy's Chat Core.
 Copyright © 2000 - 2012 the Colloquy IRC Client. Redistribution is permitted
 under the three-clause BSD license reproduced in Acknowledgements.pdf. */

/** Signs one connection in with SASL: which mechanism is chosen, when the
 exchange starts, what it answers, and what happens when the server refuses.

 The exchange runs during registration, where it holds `CAP END` back, and
 again whenever the user or a re-advertised capability asks for it. */
final class SASLNegotiator: ConnectionScoped {
	private weak var host: (any SASLHost)?
	private var state = SASLSession()
	/// Bounds the wait for the server's next word.
	private var deadline: SessionTimer?
	/// Makes the client of each SCRAM exchange; tests pick the nonce and pace
	/// the derivation.
	var makeSCRAMClient: SCRAMClientFactory = { SCRAMClient(hash: $0, username: $1, password: $2) }

	init(host: any SASLHost) {
		self.host = host
	}

	isolated deinit {
		state.scramTask?.cancel()
	}

	/// The exchange that is chosen or running.
	var exchange: SASLExchange? {
		state.exchange
	}

	/// Whether a mechanism has been named to the server and its verdict is due.
	var isNegotiating: Bool {
		state.isNegotiating
	}

	var status: SASLExchangeStatus {
		state.status
	}

	/// The mechanism of the last exchange that succeeded on this connection.
	var lastAuthenticatedMechanism: SASLMechanism? {
		state.signIn?.mechanism
	}

	/// The secret the server was given when this connection signed in.
	var disclosedSecret: SASLDisclosedSecret? {
		state.signIn?.disclosedSecret
	}

	/// The sign-in waiting for the server to acknowledge `sasl`.
	var pendingReauthentication: SASLReauthenticationRequest? {
		state.pendingReauthentication
	}

	/// The SCRAM key derivation that is running.
	var scramTask: Task<Void, Never>? {
		state.scramTask
	}

	var isDeadlineRunning: Bool {
		deadline?.isActive == true
	}

	/// `/sasl`, with what was typed after it.
	func perform(_ parsed: ParsedUserCommand) {
		guard let host else { return }
		perform(parsed, on: host)
	}

	// MARK: - Choosing a mechanism

	/// The mechanism the next exchange would use, or nil when none of `offered` can.
	func nextMechanism(from offered: [String]) -> SASLMechanism? {
		guard let host else { return nil }
		return SASLPolicy.nextMechanism(from: candidates(on: host), offered: offered, tried: state.triedMechanisms)
	}

	func selectMechanism(fromOffered mechanisms: [String]) -> Bool {
		state.offeredMechanisms = mechanisms
		guard let mechanism = nextMechanism(from: mechanisms) else {
			state.endExchange()
			return false
		}
		state.begin(mechanism, phase: .registration)
		return true
	}

	/// What the exchange may try: what registration supports, or during a
	/// re-authentication the one mechanism asked for or what the user may use.
	private func candidates(on host: any SASLHost) -> [SASLMechanism] {
		switch state.exchange?.phase ?? .registration {
		case .registration: host.config.usesSASL ? host.usableSASLMechanisms : []
		case let .reauthentication(_, explicit): explicit.map { [$0] } ?? host.usableSASLMechanisms
		}
	}

	// MARK: - Running the exchange

	/// Starts the exchange chosen for registration. `false` when there is none
	/// to start, or the connection is signed in already.
	func startExchange() -> Bool {
		guard let host, host.isCapabilityEnabled(.isIdentifiedWithSASL) == false,
		      state.isNegotiating == false, state.exchange != nil
		else {
			return false
		}
		nameMechanism(on: host)
		return true
	}

	/// Names the chosen mechanism to the server and waits for its answer.
	private func nameMechanism(on host: any SASLHost) {
		guard let mechanism = state.exchange?.mechanism else { return }
		state.exchange?.isRunning = true
		startDeadline()
		send(mechanism.wireName, on: host)
	}

	/// Moves on to the next mechanism the server offers and the session has not
	/// tried, in the same phase as the refused one.
	private func retry(on host: any SASLHost) -> Bool {
		guard let refused = state.exchange else { return false }
		if state.triedMechanisms.contains(refused.mechanism) == false {
			state.triedMechanisms.append(refused.mechanism)
		}
		guard let mechanism = nextMechanism(from: state.offeredMechanisms ?? []) else {
			return false
		}
		state.begin(mechanism, phase: refused.phase)
		nameMechanism(on: host)
		return true
	}

	/** Bounds the wait for the server's next word in the SASL exchange.

	 `AUTHENTICATE` has no reply the protocol obliges the server to send, so a
	 server that acknowledges `sasl` and then says nothing leaves capability
	 negotiation paused with `CAP END` unsent. Registration stalls until the
	 240-second retry timer takes the whole connection down, which reads as the
	 network being broken rather than as authentication failing.

	 Armed once per round rather than once per exchange. SCRAM is three
	 challenges, each of which the session answers and then waits again; one
	 timer for the whole exchange would leave the last round only what the
	 first had not spent, and abort a slow but working login partway. */
	private func startDeadline() {
		deadline?.stop()
		deadline = SessionTimer.once(after: SASLPolicy.timeout) { [weak self] in
			self?.deadlinePassed()
		}
	}

	/// Gives up on the exchange and lets negotiation finish. `disconnectOnSASLFailure`
	/// still decides whether that means carrying on unauthenticated or quitting,
	/// because a timeout is a failure to authenticate like any other.
	func deadlinePassed() {
		guard let host else { return }
		cancelScheduledWork()
		abort(reason: ConnectionSafetyStrings.SASL.timedOut, on: host)
	}

	func receiveAuthenticate(_ payload: String) {
		guard let host, state.isNegotiating else { return }

		/* The server answered, so this round is over and the next one starts:
		 the clock is what bounds the wait for the server's next word, not the
		 exchange as a whole. A 400-byte continuation is the same round still
		 arriving, and re-arming for it is right too — the payload is not
		 complete until the short chunk that ends it lands. */
		startDeadline()

		let chunk = payload == "+" ? "" : payload
		let assembled = (state.exchange?.incomingPayload ?? "") + chunk

		guard assembled.utf16.count <= SASLPolicy.maximumPayloadLength else {
			abort(reason: String(localized: .IRC.saslAuthenticationFailedTheServerSent), on: host)
			return
		}

		guard chunk.count != 400 else {
			state.exchange?.incomingPayload = assembled
			return
		}

		state.exchange?.incomingPayload = nil
		answer(assembled, on: host)
	}

	private func answer(_ serverData: String, on host: any SASLHost) {
		guard var exchange = state.exchange else { return }
		// The server owes nothing while a proof is being derived for it.
		guard state.scramTask == nil else {
			abort(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServer), on: host)
			return
		}
		let answer = exchange.answer(to: serverData, with: host, makeSCRAMClient: makeSCRAMClient)
		state.exchange = exchange

		switch answer {
		case let .send(payload):
			sendInChunks(payload, on: host)
		case .holdForConsent:
			holdForConsent(serverData, mechanism: exchange.mechanism, on: host)
		case let .deriveProof(client, message):
			deriveProof(with: client, forServerFirstMessage: message, over: host.socket)
		case let .abort(reason):
			abort(reason: reason, on: host)
		}
	}

	private func send(_ data: String, on host: any SASLHost) {
		guard host.connectionState.isConnected, data.isEmpty == false else { return }
		host.send(.authenticate, arguments: [data])
	}

	private func sendInChunks(_ payload: Data, on host: any SASLHost) {
		for chunk in SASLPolicy.wireChunks(for: payload) {
			send(chunk, on: host)
		}
	}

	/** `PLAIN` and `OAUTHBEARER` put the credential itself on the wire, so when
	 the connection cannot vouch for the server they wait for the user. The
	 server has asked for the payload and the exchange's own timer bounds the
	 wait; an answer that comes after SASL has ended, or after it moved on to
	 another mechanism, changes nothing. */
	private func holdForConsent(_ serverData: String, mechanism: SASLMechanism, on host: any SASLHost) {
		host.askToSendSASLCredential(sent: { [weak self] in
			guard let self, let host = self.host,
			      state.isNegotiating, state.exchange?.mechanism == mechanism else { return }
			answer(serverData, on: host)
		}, declined: { [weak self] in
			guard let self, let host = self.host,
			      state.isNegotiating, state.exchange?.mechanism == mechanism else { return }
			abort(reason: ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate, on: host)
		})
	}

	// MARK: - SCRAM

	/// The exchange stays on the main actor; only the PBKDF2 derivation leaves
	/// it, inside `SCRAMClient.pbkdf2Offloaded`.
	private func deriveProof(
		with client: SCRAMClient, forServerFirstMessage message: String, over socket: Connection?
	) {
		state.scramTask = Task { [weak self, weak connection = socket] in
			defer {
				if self?.state.exchange?.scramClient === client {
					self?.state.scramTask = nil
				}
			}
			guard !Task.isCancelled, let connection,
			      self?.host?.socket === connection, self?.state.exchange?.scramClient === client,
			      self?.host?.connectionState.isConnected == true, self?.host?.isTerminating == false else { return }

			do {
				let final = try await client.clientFinalMessage(forServerFirstMessage: message)
				guard !Task.isCancelled, let self, let host = expectingProof(of: client, on: connection) else { return }
				sendInChunks(Data(final.utf8), on: host)
			} catch {
				guard !Task.isCancelled, let self, let host = expectingProof(of: client, on: connection) else { return }
				abort(reason: String(localized: .IRC.saslScramAuthenticationFailed(error.localizedDescription)), on: host)
			}
		}
	}

	/// The host, when the connection and the exchange a derivation started for
	/// are still the ones the session is running.
	private func expectingProof(of client: SCRAMClient, on connection: Connection) -> (any SASLHost)? {
		guard let host, host.socket === connection,
		      state.exchange?.scramClient === client, state.isNegotiating,
		      host.connectionState.isConnected, !host.connectionState.isQuitting,
		      !host.connectionState.isDisconnecting, !host.isTerminating
		else { return nil }
		return host
	}

	/** SCRAM only buys mutual authentication if the session verified the
	 server's final message. A server that jumps straight to 900/903 without one
	 has proved nothing, so its success must not be believed.

	 The question only exists during a SCRAM exchange. Once SASL has finished,
	 a 900 is the answer to something else — a NickServ `IDENTIFY` after a
	 failed login, say — and is not turned away. */
	var isMutualAuthenticationSatisfied: Bool {
		guard let host else { return false }
		guard host.isCapabilityEnabled(.isIdentifiedWithSASL) == false,
		      state.isNegotiating, let exchange = state.exchange,
		      exchange.mechanism.credential == .passwordProof
		else {
			return true
		}

		return exchange.scramClient?.state == .authenticated
	}

	/// Ends SASL after a success numeric that the SCRAM exchange did not back up.
	func abortUnverifiedSuccess() {
		guard let host else { return }
		abort(reason: String(localized: .IRC.saslScramAuthenticationFailedTheServerDidNot), on: host)
	}

	// MARK: - The server's verdict

	/** `RPL_SASLMECHS`: the mechanisms the server would have taken.

	 The server sends this when it refuses the mechanism the session named, and
	 follows it with `ERR_SASLFAIL`. The failure is what moves the exchange on
	 to the next mechanism; this only narrows what that next one may be. Moving
	 on here as well sent the retry ahead of the 904 that belonged to the
	 refused attempt, and the 904 then ended the retry before it began. */
	func receiveMechanisms(_ list: String) {
		guard state.isNegotiating else { return }
		let mechanisms = list.components(separatedBy: CharacterSet(charactersIn: ", ")).filter { !$0.isEmpty }
		guard !mechanisms.isEmpty else { return }
		state.offeredMechanisms = mechanisms
	}

	/// The numerics that mean the server refused this SASL attempt, as opposed
	/// to 903 (success) or 907 (already authenticated).
	private static let failureNumerics: Set<ServerNumeric> = [.nicklocked, .saslfail, .sasltoolong, .saslaborted]

	func receiveResult(_ numeric: ServerNumeric) {
		guard let host, state.isNegotiating else { return }
		/* 907 during registration means a bouncer or the server signed the
		 connection in already. Afterwards it is SASL 3.2's answer to signing in
		 again where changing accounts is not allowed: the account stays. */
		if numeric == .saslalready, case .reauthentication = state.exchange?.phase {
			host.printDebugInformation(toConsole: String(localized: .IRC.saslReauthenticationNotAllowed))
			finish(failed: true, on: host)
			return
		}
		let failed = Self.failureNumerics.contains(numeric)
		if failed {
			reportBearerTokenRejection(on: host)
		}
		/* 904 is a refused attempt, not a refused login: a certificate the
		 account does not know fails EXTERNAL while the password would still
		 pass SCRAM. The exchange ends only once every mechanism both sides
		 speak has been tried. The other failures are about the account or the
		 exchange itself, and another mechanism would not change them. */
		if numeric == .saslfail, retry(on: host) {
			return
		}
		if !failed, isMutualAuthenticationSatisfied == false {
			abortUnverifiedSuccess()
			return
		}
		if !failed {
			// With 907 the server knew the account already, and no exchange proved it.
			state.signIn = numeric == .saslalready ? nil : state.exchange.map {
				SASLSignIn(mechanism: $0.mechanism, disclosedSecret: $0.disclosedSecret)
			}
			host.enableCapability(.isIdentifiedWithSASL)
			host.noteAccountAuthenticated()
		}
		finish(failed: failed, on: host)
	}

	/// Says why the server refused the token, once its 904 has arrived.
	private func reportBearerTokenRejection(on host: any SASLHost) {
		guard case let .oauth(.acknowledgedError(failure)) = state.exchange?.proof else { return }
		let status = failure.map { String(ControlCharacterDisposition.singleLine($0.status).prefix(64)) }
		if let status, status.isEmpty == false {
			host.printDebugInformation(toConsole: ConnectionSafetyStrings.SASL.oauthTokenRejected(status: status))
		} else {
			host.printDebugInformation(toConsole: ConnectionSafetyStrings.SASL.oauthTokenRejectedWithoutStatus)
		}
	}

	// MARK: - Ending the exchange

	private func abort(reason: String, on host: any SASLHost) {
		guard state.isNegotiating else { return }
		host.printDebugInformation(toConsole: reason)
		send("*", on: host)
		finish(failed: true, on: host)
	}

	private func finish(failed: Bool, on host: any SASLHost) {
		cancelScheduledWork()
		let ended = state.endExchange()
		if let ended, case let .reauthentication(wasIdentified, _) = ended.phase {
			finishReauthentication(failed: failed, wasIdentified: wasIdentified, mechanism: ended.mechanism, on: host)
			return
		}
		if failed == false, let mechanism = ended?.mechanism {
			setStatus(.succeeded(account: host.signedInAccount, mechanism: mechanism))
		} else {
			setStatus(.idle)
		}
		if failed {
			host.disableCapability(.isIdentifiedWithSASL)
			/* Disconnecting is a registration rule: a registered connection that
			 loses SASL (a CAP DEL mid-exchange, say) keeps running. */
			if host.config.disconnectOnSASLFailure, host.isLoggedIn == false {
				host.printDebugInformation(String(localized: .IRC.saslAuthenticationFailedDisconnecting))
				host.quit()
				return
			}
		}
		host.resumeCapabilityNegotiation(.sasl)
	}

	/// The server withdrew or refused `sasl`, which fails an exchange that is running.
	func capabilityRevoked() {
		guard let host, state.isNegotiating else { return }
		finish(failed: true, on: host)
	}

	/** Ends the exchange and forgets that the connection signed in.

	 An exchange that ends here no longer holds `CAP END` back. A caller still
	 negotiating advances the negotiation itself. */
	func reset() {
		cancelScheduledWork()
		host?.dropNegotiationHoldForSASL()
		state.endExchange()
		state.pendingReauthentication = nil
		state.signIn?.disclosedSecret = nil
		host?.disableCapability(.isIdentifiedWithSASL)
		setStatus(.idle)
	}

	/// The server signed the connection out, which ends whatever was running.
	func loggedOut() {
		reset()
		state.signIn = nil
	}

	/// Forgets what the server offered and refused, with the rest of its capabilities.
	func capabilitiesDidReset() {
		state.resetForTeardown()
	}

	func connectionDidReset() {
		reset()
	}

	/// Stops the deadline. A running derivation ends with its exchange.
	func cancelScheduledWork() {
		deadline?.stop()
	}

	private func setStatus(_ status: SASLExchangeStatus) {
		guard state.status != status else { return }
		state.status = status
		host?.saslExchangeStatusDidChange()
	}

	// MARK: - Signing in again

	/* SASL 3.2 re-authentication runs the exchange registration runs, with three
	 differences. It never pauses capability negotiation, a failure never ends
	 the connection, and a failure leaves the session signed in as it was. */

	/// Whether the Sign In Again command can act now.
	var canBeginReauthentication: Bool {
		guard let host else { return false }
		return host.isLoggedIn && host.offeredSASLMechanisms != nil
			&& state.isNegotiating == false && state.pendingReauthentication == nil
	}

	/** Starts signing in again, or says why it cannot.

	 With `explicit` only that mechanism is tried. When `sasl` was offered but
	 never acknowledged, it is requested first and the exchange starts on the
	 acknowledgement. */
	@discardableResult
	func beginReauthentication(using explicit: SASLMechanism?) -> SASLReauthenticationRefusal? {
		guard let host, host.isLoggedIn else { return .notRegistered }
		guard state.isNegotiating == false, state.pendingReauthentication == nil else {
			return .exchangeInProgress
		}
		guard let offered = host.offeredSASLMechanisms else { return .saslNotOffered }

		if let explicit {
			if offered.isEmpty == false, SASLPolicy.knownMechanisms(in: offered).contains(explicit) == false {
				return .mechanismNotOffered(explicit)
			}
			if case let .unavailable(reason) = host.saslAvailability(of: explicit) {
				return .mechanismUnavailable(explicit, reason)
			}
		}

		guard host.isSASLAcknowledged else {
			let candidates = explicit.map { [$0] } ?? host.usableSASLMechanisms
			guard SASLPolicy.nextMechanism(from: candidates, offered: offered, tried: []) != nil else {
				return .noUsableMechanism
			}
			state.pendingReauthentication = SASLReauthenticationRequest(explicit: explicit)
			host.requestSASLCapability()
			return nil
		}

		return startReauthentication(explicit: explicit, offered: offered, on: host)
	}

	/// Forgets how the last exchange ended, before the user starts another.
	func clearStatus() {
		setStatus(.idle)
	}

	/// The `sasl` acknowledgement after registration: a re-authentication the
	/// user asked for starts now, and so does an automatic one.
	func receivedAcknowledgementAfterRegistration() {
		guard let host else { return }
		let offered = host.offeredSASLMechanisms ?? []
		if let request = state.pendingReauthentication {
			state.pendingReauthentication = nil
			if let refusal = startReauthentication(explicit: request.explicit, offered: offered, on: host) {
				report(refusal, on: host)
			}
		} else if shouldReauthenticateAutomatically(offering: SASLPolicy.knownMechanisms(in: offered), on: host) {
			startReauthentication(explicit: nil, offered: offered, on: host)
		}
	}

	/// The server refused or withdrew `sasl` before a pending sign-in could start.
	func capabilityRequestFailed() {
		guard let host, state.pendingReauthentication != nil else { return }
		state.pendingReauthentication = nil
		report(.saslNotOffered, on: host)
	}

	/** `CAP NEW sasl=…` after registration.

	 Services coming back after a split re-advertise SASL. A session that is not
	 signed in signs in again by itself when a mechanism it can use is newly on
	 offer, subject to the per-server setting and the same credential rules as
	 the first sign-in. One that is signed in only hears that a stronger
	 mechanism is now available. */
	func offerChanged(from old: [String]?, to new: [String]) {
		guard let host, host.isLoggedIn, state.isNegotiating == false else { return }
		let previous = Set(SASLPolicy.knownMechanisms(in: old ?? []))
		let added = SASLPolicy.knownMechanisms(in: new).filter { previous.contains($0) == false }

		if host.isCapabilityEnabled(.isIdentifiedWithSASL) {
			guard let current = lastAuthenticatedMechanism,
			      let stronger = added.first(where: { mechanism in
			      	mechanism.strength < current.strength && host.usableSASLMechanisms.contains(mechanism)
			      })
			else { return }
			host.printDebugInformation(toConsole: String(localized: .IRC.saslStrongerMechanismOffered(stronger.wireName)))
			return
		}

		guard host.isSASLAcknowledged,
		      state.pendingReauthentication == nil,
		      shouldReauthenticateAutomatically(offering: new.isEmpty ? SASLMechanism.allCases : added, on: host)
		else { return }
		startReauthentication(explicit: nil, offered: new, on: host)
	}

	private func shouldReauthenticateAutomatically(offering mechanisms: [SASLMechanism], on host: any SASLHost) -> Bool {
		guard host.config.usesSASL, host.config.saslReauthenticatesAutomatically,
		      host.isCapabilityEnabled(.isIdentifiedWithSASL) == false
		else { return false }
		let supported = host.usableSASLMechanisms
		return mechanisms.contains { supported.contains($0) }
	}

	@discardableResult
	private func startReauthentication(
		explicit: SASLMechanism?, offered: [String], on host: any SASLHost
	) -> SASLReauthenticationRefusal? {
		let candidates = explicit.map { [$0] } ?? host.usableSASLMechanisms
		guard let mechanism = SASLPolicy.nextMechanism(from: candidates, offered: offered, tried: []) else {
			return .noUsableMechanism
		}

		let wasIdentified = host.isCapabilityEnabled(.isIdentifiedWithSASL)
		state.triedMechanisms = []
		state.offeredMechanisms = offered
		state.begin(mechanism, phase: .reauthentication(wasIdentified: wasIdentified, explicit: explicit))
		/* Off while the exchange runs, so the SCRAM check asks for a verified
		 server signature again instead of trusting the earlier sign-in. */
		host.disableCapability(.isIdentifiedWithSASL)
		nameMechanism(on: host)
		host.printDebugInformation(toConsole: String(localized: .IRC.saslReauthenticationStarted(mechanism.wireName)))
		setStatus(.inProgress(mechanism))
		return nil
	}

	private func finishReauthentication(
		failed: Bool, wasIdentified: Bool, mechanism: SASLMechanism, on host: any SASLHost
	) {
		if failed {
			if wasIdentified {
				host.enableCapability(.isIdentifiedWithSASL)
			}
			let text = if wasIdentified, let account = host.signedInAccount {
				String(localized: .IRC.saslReauthenticationFailedKeptAccount(account))
			} else {
				String(localized: .IRC.saslReauthenticationFailed)
			}
			host.printDebugInformation(toConsole: text)
			setStatus(.failed(reason: text))
		} else {
			let account = host.signedInAccount ?? host.userNickname
			host.printDebugInformation(toConsole: String(localized: .IRC.saslReauthenticationSucceeded(account, mechanism.wireName)))
			setStatus(.succeeded(account: host.signedInAccount, mechanism: mechanism))
		}
		/* Only the exchange's own hold is lifted: an account registration
		 still waiting keeps `CAP END` back. */
		if host.holdsNegotiationForSASL {
			host.resumeCapabilityNegotiation(.sasl)
		}
	}

	func report(_ refusal: SASLReauthenticationRefusal, on host: any SASLHost) {
		let text = refusal.localizedDescription
		host.printDebugInformation(toConsole: text)
		setStatus(.failed(reason: text))
	}
}
