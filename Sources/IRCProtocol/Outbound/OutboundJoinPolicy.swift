// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What `JOIN` accepts for a channel name and a key.

 `JOIN` takes two comma-separated lists that line up with each other, and every
 entry of both is one wire token. A key with a space or a comma in it has no
 spelling there: the server would read only its first word, or would read two
 keys and hand the second to the next channel. */
public nonisolated enum OutboundJoinPolicy {
	/// `key` as `JOIN` can carry it, or `nil` when nothing is left of it.
	///
	/// Spaces around the key are dropped and `KEYLEN` bounds what is left. A key
	/// with a space or a comma inside is refused, because cutting it there would
	/// send a different key.
	public static func sanitizedKey(_ key: String?, maximumLength: UInt) -> String? {
		guard let key = key?.trimmingCharacters(in: CharacterSet(charactersIn: " ")),
		      key.unicodeScalars.contains(where: { $0 == " " || $0 == "," }) == false
		else {
			return nil
		}

		let bounded = ProtocolLimits.truncated(key, toByteCount: Int(min(maximumLength, UInt(key.utf8.count))))

		return bounded.isEmpty ? nil : bounded
	}

	/// `channelNames` paired with the keys the user typed for them.
	///
	/// The user types keys separated by spaces, commas, or both, and the *n*th
	/// key belongs to the *n*th channel. Space-separated on the wire they became
	/// one trailing parameter, which is one key for the first channel and
	/// nothing for the rest.
	public static func targets(
		channelNames: [String],
		keyText: String,
		maximumKeyLength: UInt
	) -> [JoinBatching.Target] {
		let keys = keyText.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" })

		return channelNames.enumerated().map { index, name in
			JoinBatching.Target(
				name: name,
				key: index < keys.count ? sanitizedKey(String(keys[index]), maximumLength: maximumKeyLength) : nil
			)
		}
	}

	/// Whether `channelName` fits the server's `CHANNELLEN`.
	///
	/// A name over the limit is refused rather than cut: a truncated channel
	/// name is a different channel, so joining it would put the user somewhere
	/// they never asked to be. Zero is the server naming no limit.
	public static func channelNameFits(_ channelName: String, maximumLength: UInt) -> Bool {
		maximumLength == 0 || UInt(channelName.utf8.count) <= maximumLength
	}
}
