// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Casefolded names whose profile changed.
struct ProfileChanges {
	var nicknames: Set<String> = []
	var channels: Set<String> = []

	var isEmpty: Bool {
		nicknames.isEmpty && channels.isEmpty
	}

	mutating func formUnion(_ other: ProfileChanges) {
		nicknames.formUnion(other.nicknames)
		channels.formUnion(other.channels)
	}
}

/// Whose profiles to forget. Every case includes the channels'.
enum ProfileRemoval {
	case everyone
	/// Everyone but the user.
	case everyoneElse
	/// Channels only: the teardown drops every user after this. Users who had a
	/// profile are still reported.
	case endOfConnection
}

/// What ``ProfileMetadata`` needs of the session besides ``SessionContext``.
protocol MetadataHost: SessionContext {
	/// The server's limits, from what the current offer says.
	var offeredMetadata: MetadataCapabilityValues { get }
	/// The profile the user chose for this server, kept in its configuration.
	var profilePreference: ServerProfilePreference? { get set }
	/// The channels the session is in.
	var activeChannelNames: [String] { get }

	/// Stores a profile key for `target`: `*` for the user, a member of the
	/// directory or a channel the session is in. Reports whose profile changed.
	@discardableResult
	func applyProfileValue(_ value: String?, forKey key: String, to target: String) -> ProfileChanges
	/// Forgets profiles, and reports whose.
	func removeProfiles(_ removal: ProfileRemoval) -> ProfileChanges
	func postProfilesDidChange(_ changes: ProfileChanges, isReset: Bool)
}

extension MetadataHost {
	/// Whether metadata commands may go out now.
	var canSendMetadata: Bool {
		isCapabilityEnabled(.metadata) && (isLoggedIn || offeredMetadata.beforeConnect)
	}

	/// The target replies are compared against: `*` for the user.
	func metadataTargetKey(_ target: String) -> String {
		target == "*" || nicknameIsMyself(target) ? "*" : casefoldNickname(target)
	}
}
