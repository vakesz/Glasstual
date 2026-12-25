// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One extended message read out of a CTCP frame: the verb it names and the
 text behind it.

 `rawCommand` is the verb as it was sent, upper-cased; `verb` is `nil` when this
 session has no case for it, which is how an unknown query keeps being printed
 and answered by the name the sender used. */
public nonisolated struct CTCPMessage: Sendable, Equatable {
	public let verb: CTCPVerb?
	public let rawCommand: String
	public let arguments: String
}

public enum CTCPPolicy {
	/// The extended message `text` carries, or `nil` when it names no verb.
	public static func commandAndArguments(from text: String) -> CTCPMessage? {
		// CTCP tokens are separated by SPACE (0x20), not by Unicode whitespace.
		let parts = text.unicodeScalars.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
		guard let command = parts.first, command.isEmpty == false else { return nil }
		let rawCommand = String(command).uppercased()
		return CTCPMessage(
			verb: CTCPVerb(rawValue: rawCommand),
			rawCommand: rawCommand,
			arguments: parts.count > 1 ? String(parts[1]) : ""
		)
	}
}
