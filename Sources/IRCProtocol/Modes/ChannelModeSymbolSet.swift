// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The membership modes one channel member holds, highest rank first.
///
/// The order comes from `PREFIX`, so it is the server's, and the type keeps it.
public nonisolated struct ChannelModeSymbolSet: Hashable, Sendable {
	private var symbols: [ChannelModeSymbol]

	public init() {
		symbols = []
	}

	public init(_ symbols: some Sequence<ChannelModeSymbol>) {
		var seen: Set<ChannelModeSymbol> = []

		self.symbols = symbols.filter { seen.insert($0).inserted }
	}

	/// Reads a run of mode letters in the order they are written, which is the
	/// order the server ranked them.
	init(letters: String) {
		self.init(letters.map { ChannelModeSymbol($0) })
	}

	/// The modes as a run of letters, the form the wire and the stored
	/// configuration use.
	var letters: String {
		String(symbols.map(\.character))
	}

	public var isEmpty: Bool {
		symbols.isEmpty
	}

	/// The highest-ranked mode, which is the one a member is marked with.
	public var highest: ChannelModeSymbol? {
		symbols.first
	}

	public func contains(_ symbol: ChannelModeSymbol) -> Bool {
		symbols.contains(symbol)
	}

	public mutating func remove(_ symbol: ChannelModeSymbol) {
		symbols.removeAll { $0 == symbol }
	}

	/// Inserts `symbol` where `rank` puts it, keeping the highest first. A mode
	/// the member already holds is left where it is.
	public mutating func insert(_ symbol: ChannelModeSymbol, rankedBy rank: (ChannelModeSymbol) -> UInt) {
		guard contains(symbol) == false else {
			return
		}

		let newRank = rank(symbol)
		let index = symbols.firstIndex { rank($0) < newRank } ?? symbols.endIndex

		symbols.insert(symbol, at: index)
	}
}

nonisolated extension ChannelModeSymbolSet: Sequence {
	public func makeIterator() -> IndexingIterator<[ChannelModeSymbol]> {
		symbols.makeIterator()
	}
}

nonisolated extension ChannelModeSymbolSet: ExpressibleByStringLiteral {
	public init(stringLiteral value: String) {
		self.init(letters: value)
	}
}

nonisolated extension ChannelModeSymbolSet: CustomStringConvertible {
	public var description: String {
		letters
	}
}
