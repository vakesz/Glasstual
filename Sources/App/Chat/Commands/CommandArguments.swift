// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The arguments of a user-typed command, read left to right.
///
/// Commands are typed into a rich-text field and a few of them (ME, TOPIC,
/// MSG) have to put the formatting back on the wire, so the arguments arrive
/// as an `NSAttributedString`. This walks a cursor over that string rather
/// than deleting characters from one shared mutable attributed string: it is a
/// value, so one dispatcher pulling a token can no longer disturb the next one
/// that is handed the same line.
struct CommandArguments {
	private let source: NSAttributedString
	private var tokenizer: CommandTokenizer

	/// The fewest arguments the command asks for, from its descriptor.
	let minimumCount: Int

	init(_ source: NSAttributedString, minimumCount: Int = 0) {
		self.source = NSAttributedString(attributedString: source)
		self.minimumCount = minimumCount
		tokenizer = CommandTokenizer(source.string)
	}

	init(_ source: String, minimumCount: Int = 0) {
		self.init(NSAttributedString(string: source), minimumCount: minimumCount)
	}

	/// Everything the cursor has not passed yet, as plain text.
	var rest: String {
		String(tokenizer.remainder)
	}

	/// Everything the cursor has not passed yet, formatting intact.
	var attributedRest: NSAttributedString {
		let consumed = tokenizer.consumedUTF16Length

		guard consumed > 0 else {
			return source
		}

		guard consumed < source.length else {
			return NSAttributedString()
		}

		return source.attributedSubstring(
			from: NSRange(location: consumed, length: source.length - consumed)
		)
	}

	var isEmpty: Bool {
		rest.isEmpty
	}

	/// How many whitespace-delimited tokens are left.
	var tokenCount: Int {
		var counter = tokenizer
		var count = 0

		while counter.nextToken().isEmpty == false {
			count += 1
		}

		return count
	}

	/// Whether at least `minimumCount` arguments are left.
	var satisfiesMinimum: Bool {
		tokenCount >= minimumCount
	}

	/// Consumes and returns the next whitespace-delimited token, or the empty
	/// string once the line is exhausted.
	mutating func next() -> String {
		tokenizer.nextToken()
	}
}
