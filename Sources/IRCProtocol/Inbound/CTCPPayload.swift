// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A CTCP reply before it is framed: the verb it carries and its text.
public nonisolated struct CTCPReply: Sendable, Equatable {
	public let command: String
	public let text: String

	public nonisolated init(command: String, text: String) {
		self.command = command
		self.text = text
	}
}

/// CTCP wraps an extended message between two `0x01` bytes. ACTION is the one
/// extended message Glasstual both writes and reads, on the IRC connection and
/// on a direct chat alike, so its framing is spelled out once here instead of
/// at each of those sites.
public enum CTCPPayload {
	static let delimiter = "\u{01}"

	public static func framed(command: String, text: String?, sanitizingLineBreaks: Bool) -> String {
		var payload = text.map { "\(command) \($0)" } ?? command
		if sanitizingLineBreaks {
			payload = payload.replacingOccurrences(of: "\r", with: " ")
			payload = payload.replacingOccurrences(of: "\n", with: " ")
		}
		/* modern.ircdocs.horse defines no way to quote a delimiter inside a
		 CTCP message, so one carried in the text ends the frame at the
		 receiver: everything after it is silently dropped and what follows can
		 be read as a second extended message. Removing it is the only way to
		 send the text the user actually wrote. */
		payload = payload.replacingOccurrences(of: delimiter, with: "")
		return "\(delimiter)\(payload)\(delimiter)"
	}

	public static func action(_ message: String) -> String {
		framed(command: CTCPVerb.action.wireName, text: message, sanitizingLineBreaks: false)
	}

	/// The message inside an ACTION frame, or `nil` when the line is not one.
	/// A frame missing its closing delimiter still parses: some clients omit
	/// it.
	public static func actionText(in line: String) -> String? {
		let prefix = "\(delimiter)\(CTCPVerb.action.wireName) "
		guard line.hasPrefix(prefix) else { return nil }
		var body = line.dropFirst(prefix.count)
		if body.hasSuffix(delimiter) {
			body = body.dropLast()
		}
		return String(body)
	}
}
