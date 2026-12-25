// Copyright (c) 2015 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The text of a rule's action: one command to a line, with tokens that stand
/// for parts of the message that matched.
nonisolated enum RuleActionTemplate {
	/** The commands a rule action runs, with every token expanded.

	 The values come from the network, so the order of the steps is what keeps
	 them from becoming commands:

	 - The *template* is split into lines first. A line separator that arrives
	   inside a substituted value can then never start a command, because the
	   command boundaries were fixed before any remote text was in the string.
	 - Whether a line is a command is decided on the template line too. A line
	   that is only a token, such as `%_originalMessage_%`, `%_Parameter_1_%`
	   or `%_networkName_%`, which the server names, runs nothing whatever a
	   peer or server put in that value.
	 - The command word is literal in the template too. The word after the
	   `/`, up to the first whitespace, must be written out and hold no token:
	   `/%_Parameter_1_%`, `/ %_originalMessage_%` and `/msg%_x_%` run nothing.
	   A token in the arguments is a value; a token in the command would let
	   the sender of the message choose which command runs.
	 - Every substituted value has its own line and paragraph separators
	   stripped. `\u{2028}`, `\u{2029}`, `\u{0085}`, `\u{000B}` and `\u{000C}`
	   are all legal in an IRC message body and all count as line breaks to
	   `components(separatedBy: .newlines)`.
	 - Substitution is a single left-to-right pass. A value this pass writes is
	   never looked at again, so a message body that holds the literal text
	   `%_senderHostmask_%` stays as it was written. */
	static func commands(in template: String, replacing replacements: [String: String]) -> [String] {
		let sanitized = replacements.mapValues(removingLineBreaks)
		let tokens = sanitized.keys.sorted { $0.count > $1.count }

		return lines(of: template).compactMap { line -> String? in
			guard line.hasPrefix("/"), !line.hasPrefix("//") else { return nil }
			let template = line.dropFirst()
			let commandWord = template.prefix { $0.isWhitespace == false }
			guard commandWord.isEmpty == false, tokens.contains(where: { commandWord.contains($0) }) == false else {
				return nil
			}
			return expanding(String(template), tokens: tokens, values: sanitized)
		}
	}

	/// The user-authored template split into lines. `\n` and `\r\n` are what a
	/// text editor writes and the only separators a person can mean here; every
	/// other separator is something that arrived from the network.
	private static func lines(of template: String) -> [String] {
		template.components(separatedBy: "\n").map { line in
			line.hasSuffix("\r") ? String(line.dropLast()) : line
		}
	}

	private static func expanding(_ line: String, tokens: [String], values: [String: String]) -> String {
		guard line.contains("%_") else { return line }

		var result = ""
		var index = line.startIndex
		while index < line.endIndex {
			let remainder = line[index...]
			if let token = tokens.first(where: { remainder.hasPrefix($0) }) {
				result += values[token] ?? ""
				index = line.index(index, offsetBy: token.count)
			} else {
				result.append(line[index])
				index = line.index(after: index)
			}
		}
		return result
	}

	private static func removingLineBreaks(_ value: String) -> String {
		String(String.UnicodeScalarView(value.unicodeScalars.filter { scalar in
			!CharacterSet.newlines.contains(scalar)
		}))
	}
}
