// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

enum InboundTextPolicy {
	struct Classification {
		let text: String
		let lineType: ChatLineKind
	}

	static func classify(command: RemoteCommand?, payload: String) -> Classification {
		let isPrivmsg = command == .privmsg
		guard payload.hasPrefix("\u{1}") else {
			return Classification(text: payload, lineType: isPrivmsg ? .privateMessage : .notice)
		}
		var text = String(payload.dropFirst())
		if let close = text.firstIndex(of: "\u{1}") {
			text = String(text[..<close])
		}
		if isPrivmsg, text.utf8.count == 6, hasActionPrefix(text + " ") {
			return Classification(text: "", lineType: .action)
		}
		if isPrivmsg, hasActionPrefix(text) {
			return Classification(text: String(text.dropFirst(actionPrefix.count)), lineType: .action)
		}
		return Classification(text: text, lineType: isPrivmsg ? .ctcpQuery : .ctcpReply)
	}

	/// The CTCP verb an emote is sent as, in the casing the tag is compared in.
	private static let actionPrefix = "action "

	/** Whether `text` opens with the ACTION verb, compared as ASCII.

	 A CTCP verb is an ASCII token, so it folds as one. Folding the payload with
	 `lowercased()` would fold the whole message under Unicode rules — Turkish
	 dotless I, Kelvin sign, ligatures — and could change its length, while the
	 seven characters are dropped from the *unfolded* text. */
	private static func hasActionPrefix(_ text: String) -> Bool {
		var index = text.utf8.startIndex

		for expected in actionPrefix.utf8 {
			guard index < text.utf8.endIndex else {
				return false
			}

			let byte = text.utf8[index]
			let folded = (byte >= 0x41 && byte <= 0x5A) ? byte + 0x20 : byte

			guard folded == expected else {
				return false
			}

			index = text.utf8.index(after: index)
		}

		return true
	}

	static func lineType(_ lineType: ChatLineKind, suppressingHighlights: Bool) -> ChatLineKind {
		guard suppressingHighlights else { return lineType }
		switch lineType {
		case .action: return .actionNoHighlight
		case .privateMessage: return .privateMessageNoHighlight
		default: return lineType
		}
	}
}
