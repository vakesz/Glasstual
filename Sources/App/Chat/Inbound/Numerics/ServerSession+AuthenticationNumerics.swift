// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	func handleAuthenticationTrackingNumeric(_ numeric: ServerNumeric, message: Message, shouldPrint: Bool) {
		switch numeric {
		case .targnotify:
			if shouldPrint, message.params.count == 3 {
				printDebugInformation(String(localized: .IRC.youCannotSendPrivateMessages(message.params[1])))
			}
		case .umodegmsg: handleUserModeMessageNumeric(message, shouldPrint: shouldPrint)
		case .loggedin:
			guard message.params.count == 4, message.sender.isServer,
			      loginReplyIsAddressedToMe(message.params[0]), message.params[2] != "*",
			      !message.params[2].isEmpty else { return }
			guard scramMutualAuthenticationIsSatisfied() else {
				abortUnverifiedSASLSuccess()
				return
			}
			identity.account = message.params[2]
			noteAccountAuthenticated()
			if shouldPrint {
				printNumericSequence(message, startingAt: 3)
			}
		case .loggedout:
			guard message.params.count == 3 else { return }
			let heldNegotiation = capabilityNegotiation.holds.contains(.sasl)
			resetSASLNegotiation()
			identity.account = nil
			sasl.lastAuthenticatedMechanism = nil
			if startup.authentication == .confirmed {
				startup.authentication = .pending
			}
			if shouldPrint {
				printNumericSequence(message, startingAt: 2)
			}
			/* A logout in the middle of the registration exchange ends it, and
			 `CAP END` must not wait for an exchange that is gone. */
			if heldNegotiation {
				advanceCapabilityNegotiation()
			}
		case .saslmechs: handleSASLMechanismsNumeric(message, shouldPrint: shouldPrint)
		case .saslsuccess, .nicklocked, .saslfail, .sasltoolong, .saslaborted, .saslalready:
			handleSASLResultNumeric(numeric, message: message, shouldPrint: shouldPrint)
		default: break
		}
	}

	/// Whether a 900 names this session. SASL usually finishes before 001, when
	/// a server may still call the client `*`, or by the alternate nickname the
	/// last `NICK` offered.
	private func loginReplyIsAddressedToMe(_ target: String) -> Bool {
		if nicknameIsMyself(target) {
			return true
		}
		guard isLoggedIn == false else { return false }
		if target == "*" {
			return true
		}
		guard let sentNickname = registration.nicknameRetry.sentNickname else { return false }
		return casefoldNickname(target) == casefoldNickname(sentNickname)
	}

	private func handleUserModeMessageNumeric(_ message: Message, shouldPrint: Bool) {
		guard shouldPrint, message.params.count == 4 else { return }
		let text = String(localized: .IRC.triedToSendYouAPrivate(message.params[1], message.params[2]))
		if environment.settings.locationToSendNotices == .selectedConversation,
		   let selectedConversation = output?.selectedConversation(on: self)
		{
			printDebugInformation(text, in: selectedConversation)
		} else {
			printDebugInformation(toConsole: text)
		}
	}

	/** `RPL_SASLMECHS`: the mechanisms the server would have taken.

	 The server sends this when it refuses the mechanism the session named, and
	 follows it with `ERR_SASLFAIL`. The failure is what moves the exchange on
	 to the next mechanism; this only narrows what that next one may be. Moving
	 on here as well sent the retry ahead of the 904 that belonged to the
	 refused attempt, and the 904 then ended the retry before it began. */
	private func handleSASLMechanismsNumeric(_ message: Message, shouldPrint: Bool) {
		if shouldPrint {
			printErrorReply(message)
		}
		guard sasl.isNegotiating, message.params.count >= 2 else { return }
		let mechanisms = message.params[1]
			.components(separatedBy: CharacterSet(charactersIn: ", "))
			.filter { !$0.isEmpty }
		guard !mechanisms.isEmpty else { return }
		sasl.offeredMechanisms = mechanisms
	}

	/// The numerics that mean the server refused this SASL attempt, as opposed
	/// to 903 (success) or 907 (already authenticated).
	private static let saslFailureNumerics: Set<ServerNumeric> = [.nicklocked, .saslfail, .sasltoolong, .saslaborted]

	private func handleSASLResultNumeric(_ numeric: ServerNumeric, message: Message, shouldPrint: Bool) {
		if shouldPrint {
			if numeric == .saslsuccess {
				printReply(message)
			} else {
				printErrorReply(message)
			}
		}
		guard sasl.isNegotiating else { return }
		/* 907 during registration means a bouncer or the server signed the
		 connection in already. Afterwards it is SASL 3.2's answer to signing in
		 again where changing accounts is not allowed: the account stays. */
		if numeric == .saslalready, case .reauthentication = sasl.exchange?.phase {
			printDebugInformation(toConsole: String(localized: .IRC.saslReauthenticationNotAllowed))
			finishSASLNegotiation(failed: true)
			return
		}
		let failed = Self.saslFailureNumerics.contains(numeric)
		if failed {
			reportOAuthBearerRejection()
		}
		/* 904 is a refused attempt, not a refused login: a certificate the
		 account does not know fails EXTERNAL while the password would still
		 pass SCRAM. The exchange ends only once every mechanism both sides
		 speak has been tried. The other failures are about the account or the
		 exchange itself, and another mechanism would not change them. */
		if numeric == .saslfail, retrySASLNegotiation() {
			return
		}
		if !failed, scramMutualAuthenticationIsSatisfied() == false {
			abortUnverifiedSASLSuccess()
			return
		}
		if !failed {
			sasl.lastAuthenticatedMechanism = sasl.exchange?.mechanism
			enableCapability(.isIdentifiedWithSASL)
			noteAccountAuthenticated()
		}
		finishSASLNegotiation(failed: failed)
	}

	private func printNumericSequence(_ message: Message, startingAt index: UInt) {
		print(message.sequence(index), by: nil, in: nil, as: .debug, command: message.command,
		      receivedAt: message.receivedAt)
	}
}
