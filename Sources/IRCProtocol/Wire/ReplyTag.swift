// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** The `reply` client tag: the identifier of the message a line answers.

 The specification spells it without the `draft/` prefix, while deployed
 clients and bouncers send `+draft/reply`. Both are read, and both are sent so
 that either kind of client shows the reply. */
public nonisolated enum ReplyTag {
	/// The spellings, the ratified one first.
	static let names = ["+reply", "+draft/reply"]

	/// The message the tags answer, or `nil` when they answer none. The
	/// ratified spelling wins where the two disagree.
	public static func identifier(in tags: [String: String]?) -> String? {
		guard let tags else { return nil }
		return names.lazy.compactMap { tags[$0] }.first { $0.isEmpty == false }
	}

	/// The tags that mark a line as an answer to `messageIdentifier`.
	public static func tags(for messageIdentifier: String) -> [String: String] {
		Dictionary(uniqueKeysWithValues: names.map { ($0, messageIdentifier) })
	}
}
