// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One channel-user mode letter, as advertised through ISUPPORT `PREFIX`.
///
/// Which letters exist is the server's to decide, so this carries no cases of
/// its own; it exists so that a mode is not passed around as a `String` that
/// might hold none, one or several of them.
nonisolated struct ChannelModeSymbol: Hashable, Sendable, CustomStringConvertible {
	let character: Character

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

	var description: String {
		String(character)
	}
}
