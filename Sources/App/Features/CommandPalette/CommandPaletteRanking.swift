// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// Which entries a query shows, and in which order.
enum CommandPaletteRanking {
	/// The lowest score at which scattered letters match a conversation's name.
	static let minimumScatteredScore = 0.5

	/// How well an entry matches, best first.
	private enum Tier: Int {
		/// The first search term begins with the query.
		case prefix
		/// Every typed word begins a word of the search terms.
		case words
		/// The search terms contain every typed word.
		case contained
		/// The letters appear in order in a conversation's name.
		case scattered
	}

	private struct Match {
		let entry: CommandPaletteEntry
		let tier: Tier
		var score = 0.0
	}

	/** The entries `query` finds, best first.

	 Entries that cannot be chosen come last. After that the tier decides, then
	 the kind of entry; conversations of the selected server come before those of
	 the others. Equal matches keep the order they came in, so rows do not shuffle
	 between redraws. */
	static func matches(_ entries: [CommandPaletteEntry], query: String) -> [CommandPaletteEntry] {
		let typed = normalized(query.trimmingCharacters(in: .whitespacesAndNewlines))
		guard typed.isEmpty == false else { return [] }

		/* The end of the query is kept: a space after a command's name says the
		 name is finished. */
		let commandLine = normalized(String(query.drop(while: \.isWhitespace)))
		let matches = commandLine.hasPrefix("/")
			? entries.compactMap { slashMatch($0, commandLine: commandLine) }
			: entries.compactMap { match($0, typed: typed) }

		return matches.enumerated()
			.sorted { left, right in
				let (leftKey, rightKey) = (sortKey(left.element), sortKey(right.element))
				if leftKey != rightKey {
					return leftKey.lexicographicallyPrecedes(rightKey)
				}
				if left.element.score != right.element.score {
					return left.element.score > right.element.score
				}
				return left.offset < right.offset
			}
			.map(\.element.entry)
	}

	/// What decides before the score does, most important first.
	private static func sortKey(_ match: Match) -> [Int] {
		[
			match.entry.isEnabled ? 0 : 1,
			match.tier.rawValue,
			match.entry.kind.rawValue,
			match.entry.isOnSelectedServer ? 0 : 1,
		]
	}

	/// A query that starts with a slash is a command line, and finds slash
	/// commands by name alone, as the message field does.
	private static func slashMatch(_ entry: CommandPaletteEntry, commandLine: String) -> Match? {
		guard case let .slashCommand(name) = entry.action else { return nil }
		let command = normalized(name)
		let line = commandLine.dropFirst()
		let typedName = line.prefix { $0.isWhitespace == false }
		if command == typedName {
			return Match(entry: entry, tier: .prefix)
		}
		guard typedName.endIndex == line.endIndex, command.hasPrefix(typedName) else { return nil }
		return Match(entry: entry, tier: .words)
	}

	private static func match(_ entry: CommandPaletteEntry, typed: String) -> Match? {
		let query = withoutSigil(typed)
		let words = query.split(whereSeparator: \.isWhitespace)
		let terms = entry.searchTerms.map(normalized)
		guard let name = terms.first, words.isEmpty == false else { return nil }

		let score = entry.kind == .conversation
			? Double(name.matchScore(against: query, lengthPenaltyWeight: 1))
			: 0
		let tier: Tier
		if withoutSigil(name).hasPrefix(query) {
			tier = .prefix
		} else if words.allSatisfy({ word in terms.contains { hasWord(startingWith: word, in: $0) } }) {
			tier = .words
		} else if words.allSatisfy({ word in terms.contains { $0.contains(word) } }) {
			tier = .contained
		} else if score >= minimumScatteredScore {
			tier = .scattered
		} else {
			return nil
		}

		var matched = entry
		if entry.kind == .settings {
			matched.detail = matchedLabel(in: entry.searchTerms, normalizedTerms: terms, words: words)
		}
		return Match(entry: matched, tier: tier, score: score)
	}

	/// The setting that explains why a page was found, or `nil` when the page's
	/// own title does.
	private static func matchedLabel(in labels: [String], normalizedTerms: [String], words: [Substring]) -> String? {
		let index = normalizedTerms.firstIndex { term in words.allSatisfy { term.contains($0) } }
			?? normalizedTerms.indices.dropFirst().first { index in
				words.contains { normalizedTerms[index].contains($0) }
			}
		guard let index, index > 0 else { return nil }
		return labels[index]
	}

	private static func hasWord(startingWith prefix: Substring, in term: String) -> Bool {
		term.split { $0.isLetter == false && $0.isNumber == false }.contains { $0.hasPrefix(prefix) }
	}

	private static func normalized(_ text: String) -> String {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
	}

	/// `#swift` and `/topic` are found by their names. A query of nothing but
	/// the mark still searches for the mark.
	private static func withoutSigil(_ text: String) -> String {
		let name = text.drop { $0 == "#" || $0 == "/" }
		return name.isEmpty ? text : String(name)
	}
}
