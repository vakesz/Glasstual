// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** Someone visible to this session.

 A value. `id` is the person: it is minted once, when the session first sees the
 nickname, and travels through every edit and every rename, so a copy taken to
 be edited and handed back to the directory still names the same person. The
 state that belongs to the person rather than to this snapshot of them -- which
 channels they are in, the away texts printed, the removal timer -- lives in the
 session's `UserPersistentStore` for that `id`.

 Editing means taking a copy, editing that, and handing it back to the directory
 (`ServerSession.modify(_:block:)`), which relinks the channels the person is in. */
nonisolated struct User: Identifiable, Hashable, Sendable, CustomStringConvertible {
	/// The person, stable across renames and edits.
	let id: UUID

	var nickname: String
	var username: String?
	var address: String?
	var realName: String?
	var account: String?
	var isAway = false {
		didSet {
			if isAway == false {
				awayText = nil
			}
		}
	}

	/// What the person said when they went away. Gone as soon as they return.
	private(set) var awayText: String?
	var isIRCop = false
	var isBot = false
	/// What the person set about themselves through `draft/metadata-2`.
	var profile = UserProfile()

	init(nickname: String) {
		id = UUID()
		self.nickname = nickname
	}

	var hostmaskFragment: String? {
		guard let username, let address else {
			return nil
		}

		return "\(username)@\(address)"
	}

	var hostmask: String? {
		guard let username, let address else {
			return nil
		}

		return "\(nickname)!\(username)@\(address)"
	}

	/// The ban mask the setting asks for. The format is passed in because a
	/// user does not know its session; `ServerSession.banMask(for:)` reads it.
	func banMask(format: HostmaskBanFormat) -> String {
		guard let username, let address else {
			return "\(nickname)!*@*"
		}

		switch format {
		case .whnin:
			return "*!*@\(address)"
		case .whainn:
			return "*!\(username)@\(address)"
		case .whanni:
			return "\(nickname)!*@\(address)"
		case .exact:
			return "\(nickname)!\(username)@\(address)"
		}
	}

	/// Characters kept of an away text before it is cut with an ellipsis.
	static let maximumAwayTextLength = 400

	/// The visible line of an away text as the server sent it, or `nil` when
	/// it says nothing.
	static func awayText(fromWireValue value: String) -> String? {
		VisibleLine.make(from: value, maximumLength: maximumAwayTextLength, keepsJoiners: true)
	}

	mutating func markAsAway() {
		isAway = true
	}

	/// Marks the person away with the text the server sent, which replaces the
	/// one they had.
	mutating func markAsAway(wireText: String) {
		isAway = true
		awayText = Self.awayText(fromWireValue: wireText)
	}

	mutating func markAsReturned() {
		isAway = false
	}

	var description: String {
		"<User \(nickname)>"
	}
}

/** The state that belongs to a person rather than to one ``User`` value.

 A `User` is a value, so a copy taken to be edited would copy this too. The
 session keeps one store per `User.ID` and hands it out by identity, which is
 what makes the removal timer and the printed away texts survive an edit, and
 keeps a throwaway copy from retiring the live person's timer. */
@MainActor
final class UserPersistentStore {
	/// The channels the person is in. The member itself lives in each channel's
	/// member list; this records only where to look.
	var relatedChannels: Set<Conversation> = []

	/// The away text last printed about the person, by the conversation it was
	/// printed in.
	var printedAwayTexts: [String: String] = [:]

	/// Retires the person once they have been in no channel for long enough.
	var removeUserTask: Task<Void, Never>?

	/// Stops the removal timer. The session calls it when it drops the store;
	/// a `deinit` cannot, because the task is main-actor state.
	func cancelRemoveUserTimer() {
		removeUserTask?.cancel()
		removeUserTask = nil
	}
}
