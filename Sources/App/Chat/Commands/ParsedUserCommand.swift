// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// A line the user typed into the input field, split into its command and the
/// arguments that follow it.
struct ParsedUserCommand {
	/// The command exactly as typed. Syntax messages quote it and unknown
	/// commands are handed to a user script or to the server under it.
	let command: String

	/// The command the name resolves to, absent when the session has never heard
	/// of it. Handlers switch on this rather than on the string.
	let localCommand: LocalCommand?

	var arguments: CommandArguments

	var isDeveloperModeOnly: Bool {
		localCommand?.isDeveloperModeOnly ?? false
	}

	init?(_ input: String) {
		self.init(NSAttributedString(string: input))
	}

	init?(_ source: NSAttributedString) {
		guard source.length > 0 else {
			return nil
		}

		var line = source

		if line.string.hasPrefix("/") {
			line = line.attributedSubstring(from: NSRange(location: 1, length: line.length - 1))
		}

		var tokenizer = CommandTokenizer(line.string)
		let name = tokenizer.nextToken()
		guard !name.isEmpty else { return nil }
		let remainder = line.attributedSubstring(
			from: NSRange(
				location: tokenizer.consumedUTF16Length,
				length: line.length - tokenizer.consumedUTF16Length
			)
		)

		command = name
		localCommand = LocalCommand(typedName: name)
		arguments = CommandArguments(remainder, minimumCount: localCommand?.descriptor.minimumArguments ?? 0)
	}
}
