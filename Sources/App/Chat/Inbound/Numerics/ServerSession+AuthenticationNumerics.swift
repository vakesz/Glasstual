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
			guard sasl.isMutualAuthenticationSatisfied else {
				sasl.abortUnverifiedSuccess()
				return
			}
			identity.account = message.params[2]
			noteAccountAuthenticated()
			if shouldPrint {
				printNumericSequence(message, startingAt: 3)
			}
		case .loggedout:
			guard message.params.count == 3 else { return }
			let heldNegotiation = holdsNegotiationForSASL
			sasl.loggedOut()
			identity.account = nil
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
		case .saslmechs:
			if shouldPrint {
				printErrorReply(message)
			}
			if message.params.count >= 2 {
				sasl.receiveMechanisms(message.params[1])
			}
		case .saslsuccess, .nicklocked, .saslfail, .sasltoolong, .saslaborted, .saslalready:
			if shouldPrint {
				if numeric == .saslsuccess {
					printReply(message)
				} else {
					printErrorReply(message)
				}
			}
			sasl.receiveResult(numeric)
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

	private func printNumericSequence(_ message: Message, startingAt index: UInt) {
		print(message.sequence(index), by: nil, in: nil, as: .debug, command: message.command,
		      receivedAt: message.receivedAt)
	}
}
