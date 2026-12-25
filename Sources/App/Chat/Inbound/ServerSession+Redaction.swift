// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	/// Whether the server accepts `REDACT`: it is negotiated and the session is
	/// registered.
	var supportsMessageRedaction: Bool {
		isLoggedIn && isCapabilityEnabled(.messageRedaction)
	}

	/** Asks the server to delete a message in `conversation`.

	 Nothing changes locally until the server relays the `REDACT` back, or answers
	 with a `FAIL`. Returns whether a request went out. */
	@discardableResult
	func redactMessage(withIdentifier identifier: String, in conversation: Conversation, reason: String?) -> Bool {
		guard supportsMessageRedaction, conversation.isConsole == false, identifier.isEmpty == false else {
			return false
		}
		var arguments = [conversation.name, identifier]
		if let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), reason.isEmpty == false {
			arguments.append(reason)
		}
		send(.redact, arguments: arguments)
		return true
	}

	/** IRCv3 `draft/message-redaction`: `REDACT <target> <msgid> [:reason]`.

	 The server relays it to every member who negotiated the capability, the
	 sender included, so the broadcast is also the confirmation of a deletion the
	 reader asked for: nothing is removed locally before it arrives. */
	func receiveRedact(_ message: Message) {
		guard isCapabilityEnabled(.messageRedaction), message.params.count >= 2 else { return }
		let identifier = message.params[1]
		guard identifier.isEmpty == false else { return }
		// Ahead of the lookup: the conversation it was sent in may be closed.
		mentions?.forgetMention(ofMessage: identifier, on: self)
		guard let conversation = conversation(forTargetedMessage: message) else { return }

		/* The view owns the stored line while it exists. Without one, the
		 conversation's history is redacted directly. */
		if let presentation = conversation.presentation {
			presentation.noteRedaction(ofMessageIdentifier: identifier)
		} else {
			environment.services.scrollback.redactMessage(withIdentifier: identifier, inView: conversation.uniqueIdentifier)
		}

		/* A replayed redaction was logged when it first arrived. */
		guard message.isReplayed == false else { return }
		var event = ChatLine()
		event.receivedAt = message.receivedAt
		event.messageBody = String(localized: .IRC.redactionLogged(message.senderNickname ?? "", identifier))
		conversation.writeToLogFile(event)
	}

	/// A `FAIL REDACT <code> <target> [<msgid>] :<description>`, printed in the
	/// conversation the deletion was asked for.
	func receiveRedactionFailure(_ message: Message) {
		guard message.params.count >= 3 else { return }
		let failure = RedactionFailure(code: message.params[1], description: message.params.last ?? "")
		let conversation = message.params.count > 3 ? findConversation(message.params[2]) : nil
		let text = String(localized: .IRC.redactionFailed(failure.explanation))
		guard applyMessageRules(to: message, text: text, destination: conversation) else { return }
		print(text, by: nil, in: conversation, as: .debug, command: message.command, receivedAt: message.receivedAt)
	}
}

/** Why a server refused a `REDACT`, from the code its `FAIL REDACT` carried.

 The codes belong to the draft/message-redaction specification. A code the
 build does not know keeps the server's own description, so a refusal is never
 reported as less than the server said. */
enum RedactionFailure: Equatable, Sendable {
	case forbidden
	case windowExpired
	case unknownMessage
	case invalidTarget
	case other(description: String)

	init(code: String, description: String) {
		self = switch code.uppercased() {
		case "REDACT_FORBIDDEN": .forbidden
		case "REDACT_WINDOW_EXPIRED": .windowExpired
		case "UNKNOWN_MSGID": .unknownMessage
		case "INVALID_TARGET": .invalidTarget
		default: .other(description: description)
		}
	}

	/// The explanation the reader sees, already localized.
	var explanation: String {
		switch self {
		case .forbidden: String(localized: .IRC.redactionForbidden)
		case .windowExpired: String(localized: .IRC.redactionWindowExpired)
		case .unknownMessage: String(localized: .IRC.redactionUnknownMessage)
		case .invalidTarget: String(localized: .IRC.redactionInvalidTarget)
		case let .other(description): description
		}
	}
}
