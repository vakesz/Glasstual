// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One `MODE` command's arguments after the channel name.

 A mode change is a mode string and the parameters that pair with it, and the
 two are separate tokens on the wire. They stay separate here, so a parameter
 never has to be found again in joined text. */
public nonisolated struct ModeChangeGroup: Sendable, Equatable {
	/// The mode string, signs included: `+ooo`, `-k+l`, `+nt`.
	public internal(set) var symbols: String
	/// The parameters the mode string's letters pair with, in order.
	var parameters: [String]

	public init(symbols: String, parameters: [String] = []) {
		self.symbols = symbols
		self.parameters = parameters
	}

	/// The group as the wire arguments that follow the channel name.
	public var wireArguments: [String] {
		[symbols] + parameters
	}
}
