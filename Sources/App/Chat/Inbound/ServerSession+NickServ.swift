// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// Notices from the network's services, and the identification they ask for.
extension ServerSession {
	func noticeIsFromServices(_ message: Message) -> Bool {
		ServiceNoticePolicy.noticeIsFromServices(
			senderIsServer: message.sender.isServer,
			senderAddress: message.sender.address,
			serverAddress: serverAddress
		)
	}

	func processNickServNotice(_ text: String, from message: Message) {
		guard !message.isReplayed, message.params.first.map(nicknameIsMyself) == true, noticeIsFromServices(message) else { return }

		let action = ServiceNoticePolicy.nickServAction(
			for: (text as NSString).stripIRCEffects,
			context: nickServContext()
		)
		switch action {
		case let .sendIdentification(target, text):
			sendUnprinted(.privmsg, to: target, text: text)
			noteIdentificationSent()
		case .identificationSucceeded:
			noteAccountAuthenticated()
		case .identificationWithheld:
			reportWithheldCredentials()
		case nil:
			break
		}
	}

	private func nickServContext() -> ServiceNoticePolicy.NickServContext {
		let isIdentifiedWithSASL = isCapabilityEnabled(.isIdentifiedWithSASL)

		return .init(
			isWaiting: startup.authentication.identificationIsOutstanding,
			isIdentifiedWithSASL: isIdentifiedWithSASL,
			permitsCredentialsInClear: permitsCredentialsInClear,
			// Read only where it could be sent: a session SASL authenticated
			// never touches the keychain for a NickServ notice.
			password: isIdentifiedWithSASL ? nil : sessionNicknamePassword,
			nickname: config.nickname,
			serverAddress: serverAddress,
			sendsAuthenticationToUserServ: config.sendAuthenticationRequestsToUserServ,
			needsIdentificationTokens: NickServTokens.needsIdentification,
			successfulIdentificationTokens: NickServTokens.identified
		)
	}

	/** Sends the identification services asked for while the connection could
	 not carry the password, once the user has allowed it. Services asked once
	 and may not ask again, so the answer cannot wait for the next notice.
	 Does nothing when the session is already identified or is waiting on an answer. */
	func identifyAfterCredentialConsent() {
		guard case let .sendIdentification(target, text) = ServiceNoticePolicy.identificationAction(for: nickServContext()) else {
			return
		}
		sendUnprinted(.privmsg, to: target, text: text)
		noteIdentificationSent()
	}
}
