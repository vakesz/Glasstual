// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Who a message is addressed to, read the way the server that relays it reads it.

 A target such as `@#channel` reaches only the members with that status or
 above. The conversation it belongs to is still `#channel`, so the prefix is
 split off once, here, and everything that looks a conversation up uses
 ``name``. */
public nonisolated struct MessageTarget: Sendable, Equatable {
	/// The target as it stands on the wire.
	public let wireName: String
	/// The `STATUSMSG` prefix, for a target that has one.
	public let statusPrefix: String?
	/// The channel or nickname, without the prefix.
	public let name: String
	public let isChannel: Bool

	@MainActor
	public init(_ wireName: String, support: ISupport) {
		let prefix = support.extractStatusMessagePrefix(fromTargetNamed: wireName)
		self.wireName = wireName
		statusPrefix = prefix.isEmpty ? nil : prefix
		name = String(wireName.dropFirst(prefix.count))
		isChannel = support.isChannelName(name)
	}
}

public extension ISupport {
	/// Whether `name` starts the way this server's channel names do. `~#` is
	/// accepted everywhere: a bouncer's partyline uses it without advertising it.
	func isChannelName(_ name: String) -> Bool {
		guard let first = name.first else { return false }
		return name.hasPrefix("~#") || table.channelNamePrefixes.contains(String(first))
	}

	/// Whether `name` is one channel and nothing else. A name a stranger or a
	/// server chose is checked with this before it is joined: `JOIN` takes a
	/// list, so a comma in the name would join the channels after it too.
	func isSingleChannelName(_ name: String) -> Bool {
		isChannelName(name) && name.rangeOfCharacter(from: Self.channelNameSeparators) == nil
	}

	private static let channelNameSeparators = CharacterSet(charactersIn: ",")
		.union(.whitespacesAndNewlines).union(.controlCharacters)
}
