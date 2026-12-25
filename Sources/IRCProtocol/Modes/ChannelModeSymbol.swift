// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One mode letter, as `CHANMODES`, `PREFIX` and `MODE` name it.
///
/// Which letters exist is the server's to decide, so this carries no cases of
/// its own; it exists so that a mode is not passed around as a `String` that
/// might hold none, one or several of them.
public nonisolated struct ChannelModeSymbol: Hashable, Sendable, CustomStringConvertible {
	public let character: Character

	init(_ character: Character) {
		self.character = character
	}

	/// Reads exactly one mode letter, or nothing.
	init?(_ text: String) {
		guard text.count == 1, let character = text.first else {
			return nil
		}

		self.init(character)
	}

	public var description: String {
		String(character)
	}
}

/// A letter known when the code is written can be spelled as a literal, which
/// the compiler holds to one character.
nonisolated extension ChannelModeSymbol: ExpressibleByExtendedGraphemeClusterLiteral {
	public init(extendedGraphemeClusterLiteral character: Character) {
		self.init(character)
	}
}

/// Letters sort by character, which is the order a mode string is written in.
nonisolated extension ChannelModeSymbol: Comparable {
	public static func < (lhs: Self, rhs: Self) -> Bool {
		lhs.character < rhs.character
	}
}
