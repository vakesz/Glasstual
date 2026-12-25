// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Metadata key names this client reads, and the key grammar.

 The names are the IRCv3 registry's user and channel keys. */
nonisolated enum MetadataKey {
	static let avatar = "avatar"
	static let displayName = "display-name"
	static let color = "color"
	static let pronouns = "pronouns"
	static let status = "status"
	static let homepage = "homepage"
	/// The software a bot runs. A person has none, so nothing here sets it.
	static let bot = "bot"

	/// The keys a profile is made of, in order of preference.
	static let profileKeys = [displayName, avatar, color, pronouns, status, homepage, bot]

	/// The keys that go from the server when a remembered profile lacks them.
	/// The others may have been set by another client and are left alone.
	static let keysRemovedWhenForgotten = [displayName, avatar, color]

	/// A valid key is non-empty and holds only `a-z`, `0-9`, `_`, `.`, `/` and `-`.
	static func isValid(_ key: String) -> Bool {
		key.isEmpty == false && key.utf8.allSatisfy { byte in
			switch byte {
			case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "0") ... UInt8(ascii: "9"),
			     UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "/"), UInt8(ascii: "-"):
				true
			default:
				false
			}
		}
	}
}
