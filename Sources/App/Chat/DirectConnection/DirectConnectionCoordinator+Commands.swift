// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** `/dcc`: offering files and chats, answering the questions DCC asks, and
 managing the certificates secure connections are trusted by.

 Every question a DCC alert asks can be answered here too, by the short
 identifier the transcript prints beside it, so nothing about a connection
 depends on the alert being on screen. */
extension DirectConnectionCoordinator {
	func perform(
		_ input: CommandArguments,
		command: String,
		targetConversation: Conversation?,
		on host: any DirectConnectionHost
	) {
		var input = input
		let subcommand = input.next().lowercased()
		switch subcommand {
		case "chat", "schat":
			let secure = subcommand == "schat" || host.environment.settings.fileTransferOffersAreSecure
			startChat(from: &input, secure: secure, command: command, targetConversation: targetConversation, on: host)
		case "send", "ssend":
			let secure = subcommand == "ssend" || host.environment.settings.fileTransferOffersAreSecure
			offerFile(from: &input, secure: secure, command: command, on: host)
		case "accept", "decline", "trust":
			/* Answering a question is the message field's: the window reads
			 these before a typed line gets here. */
			host.refuseUntypedPromptAnswer()
		case "fingerprint":
			printOwnFingerprint(on: host)
		case "certificates":
			let nickname = input.next()
			printSavedCertificates(for: nickname.isEmpty ? nil : nickname, on: host)
		case "forget":
			let nickname = input.next()
			guard nickname.isEmpty == false else {
				host.printInvalidSyntaxMessage(for: command)
				return
			}
			forgetCertificates(for: nickname, on: host)
		default:
			host.printInvalidSyntaxMessage(for: command)
		}
	}

	private func startChat(
		from input: inout CommandArguments,
		secure: Bool,
		command: String,
		targetConversation: Conversation?,
		on host: any DirectConnectionHost
	) {
		guard host.isLoggedIn else {
			host.printDebugInformation(toConsole: String(localized: .IRC.failedToSendDataToServer))
			return
		}
		var nickname = input.next()
		if nickname.isEmpty, let targetConversation {
			if targetConversation.isDirect {
				nickname = targetConversation.name
			} else if targetConversation.isDirectChat {
				nickname = targetConversation.directChatConnection?
					.peerNickname ?? String(targetConversation.name.dropFirst())
			}
		}
		guard !nickname.isEmpty, host.stringIsNickname(nickname) else {
			host.printInvalidSyntaxMessage(for: command)
			return
		}
		chats.start(withNickname: nickname, secure: secure)
	}

	private func offerFile(
		from input: inout CommandArguments, secure: Bool, command: String, on host: any DirectConnectionHost
	) {
		let nickname = input.next()
		let path = (input.rest.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
		guard !nickname.isEmpty, host.stringIsNickname(nickname), !path.isEmpty else {
			host.printInvalidSyntaxMessage(for: command)
			return
		}
		host.environment.services.fileTransfers.presenter?.offerSender(
			for: host.owningSession, nickname: nickname, path: path, autoOpen: true, accessURL: nil, secure: secure
		) { [weak host] identifier in
			if identifier == nil {
				host?.printDebugInformation(String(localized: .IRC.fileAtCouldNotBeOffered(path)))
			}
		}
	}

	// MARK: - Certificates

	private func printOwnFingerprint(on host: any DirectConnectionHost) {
		Task { [weak host, questions] in
			do {
				let identity = try await questions.localIdentity()
				host?.printDebugInformation(String(localized: .IRC.dccOwnFingerprint(identity.fingerprint.formatted)))
			} catch {
				host?.printDebugInformation(String(localized: .IRC.dccOwnFingerprintUnavailable(error.localizedDescription)))
			}
		}
	}

	private func printSavedCertificates(for nickname: String?, on host: any DirectConnectionHost) {
		let store = host.environment.services.dccPeerCertificates
		let network = host.uniqueIdentifier
		let caseMapping = host.supportInfo.caseMapping
		Task { [weak host] in
			let pins: [DCCPeerPin] = if let nickname {
				await store.pins(network: network, nickname: nickname, caseMapping: caseMapping)
			} else {
				await store.all()[network]?.values.flatMap(\.self) ?? []
			}
			guard let host else { return }
			guard pins.isEmpty == false else {
				host.printDebugInformation(String(localized: nickname.map { .IRC.dccSavedCertificatesNoneForNickname($0) }
						?? .IRC.dccSavedCertificatesNone))
				return
			}
			for pin in pins.sorted(by: { $0.nickname.localizedStandardCompare($1.nickname) == .orderedAscending }) {
				host.printDebugInformation(String(localized: .IRC.dccSavedCertificateRow(
					pin.nickname,
					pin.fingerprint.formatted,
					pin.firstTrusted.formatted(date: .abbreviated, time: .shortened),
					pin.lastSeen.formatted(date: .abbreviated, time: .shortened)
				)))
			}
		}
	}

	private func forgetCertificates(for nickname: String, on host: any DirectConnectionHost) {
		let store = host.environment.services.dccPeerCertificates
		let network = host.uniqueIdentifier
		let caseMapping = host.supportInfo.caseMapping
		Task { [weak host] in
			do {
				try await store.forget(network: network, nickname: nickname, caseMapping: caseMapping)
				host?.printDebugInformation(String(localized: .IRC.dccSavedCertificatesForgotten(nickname)))
			} catch {
				host?.printDebugInformation(
					String(localized: .IRC.dccSavedCertificatesForgetFailed(nickname, error.localizedDescription))
				)
			}
		}
	}
}
