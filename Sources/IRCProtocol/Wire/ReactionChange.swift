// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** The `draft/react` and `draft/unreact` client tags: a reaction somebody added
 to a message, or took back from it. ``ReplyTag`` names the message. */
public nonisolated enum ReactionChange: Equatable, Sendable {
	case added(String)
	case withdrawn(String)

	private static let addedName = "+draft/react"
	private static let withdrawnName = "+draft/unreact"

	/// What `tags` ask for. `nil` where they name no reaction, and where they
	/// carry both tags, which contradict each other.
	public init?(tags: [String: String]?) {
		switch (tags?[Self.addedName], tags?[Self.withdrawnName]) {
		case let (emoji?, nil) where emoji.isEmpty == false: self = .added(emoji)
		case let (nil, emoji?) where emoji.isEmpty == false: self = .withdrawn(emoji)
		default: return nil
		}
	}

	public var emoji: String {
		switch self {
		case let .added(emoji), let .withdrawn(emoji): emoji
		}
	}

	/// The name and value the change is sent under.
	public var tag: (name: String, value: String) {
		switch self {
		case let .added(emoji): (Self.addedName, emoji)
		case let .withdrawn(emoji): (Self.withdrawnName, emoji)
		}
	}
}
