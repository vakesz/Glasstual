// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** How much text goes to a conversation in one go without asking.

 The message field asks before it sends more. Where nobody can be asked, such
 as in a shortcut or a notification, more is not sent. */
nonisolated enum MessageFloodLimit {
	static let maximumLines = 4
	/// In UTF-16 code units.
	static let maximumLength = 2040

	static func admits(lines: Int, length: Int) -> Bool {
		lines <= maximumLines && length <= maximumLength
	}

	static func admits(_ text: String) -> Bool {
		admits(
			lines: text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count,
			length: text.utf16.count
		)
	}
}
