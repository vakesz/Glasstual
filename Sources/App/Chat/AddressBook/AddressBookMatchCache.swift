// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Remembers which address book entry a hostmask matched.
///
/// The entries and the casemapping are passed in at every lookup. The hostmasks
/// are compiled for that pair once, and everything remembered is dropped when a
/// lookup brings another list or another mapping, so an answer always belongs to
/// the list and the mapping it was asked with.
final class AddressBookMatchCache {
	private struct CompiledEntry {
		let entry: AddressBookEntry
		let matcher: AddressBookEntryMatcher
	}

	private var entries: [AddressBookEntry] = []
	private var caseMapping: ISupportCaseMapping?
	private var compiled: [CompiledEntry] = []
	/// Hostmask to the rule that matched it, or to `nil` when nothing did. The
	/// oldest answer is dropped past the limit.
	private var matches: [String: AddressBookEntry?] = [:]
	private var matchOrder: [String] = []
	private static let matchLimit = 100

	func clearCachedMatches() {
		matches.removeAll()
		matchOrder.removeAll()
	}

	func clearCachedMatches(forHostmask hostmask: String) {
		matches.removeValue(forKey: hostmask)
		matchOrder.removeAll { $0 == hostmask }
	}

	func findIgnores(
		forHostmask hostmask: String,
		in entries: [AddressBookEntry],
		caseMapping: ISupportCaseMapping
	) -> [AddressBookEntry] {
		guard let match = findAddressBookEntry(forHostmask: hostmask, in: entries, caseMapping: caseMapping) else {
			return []
		}

		if match.entryType == .ignore {
			return match.muteMessages && !match.ignoresEvents ? [] : [match]
		}

		guard match.entryType == .mixed else {
			return []
		}

		return match.parentEntries?.filter {
			$0.entryType == .ignore && ($0.muteMessages == false || $0.ignoresEvents)
		} ?? []
	}

	func findAddressBookEntry(
		forHostmask hostmask: String,
		in entries: [AddressBookEntry],
		caseMapping: ISupportCaseMapping
	) -> AddressBookEntry? {
		compileIfNeeded(entries, caseMapping: caseMapping)

		if let cached = matches[hostmask] {
			return cached
		}

		let match = Self.merged(compiled.filter { $0.matcher.matches(hostmask: hostmask) }.map(\.entry))

		matches[hostmask] = .some(match)
		matchOrder.append(hostmask)

		if matchOrder.count > Self.matchLimit {
			matches.removeValue(forKey: matchOrder.removeFirst())
		}

		return match
	}

	/// An unchanged list shares its storage with the copy kept here, so the
	/// comparison is a pointer check in the ordinary case.
	private func compileIfNeeded(_ entries: [AddressBookEntry], caseMapping: ISupportCaseMapping) {
		guard self.caseMapping != caseMapping || self.entries != entries else { return }

		clearCachedMatches()
		self.entries = entries
		self.caseMapping = caseMapping
		compiled = entries.map {
			CompiledEntry(entry: $0, matcher: AddressBookEntryMatcher(
				entryType: $0.entryType, hostmask: $0.hostmask, caseMapping: caseMapping
			))
		}
	}

	/// The one rule that matched, or a mixed rule with every flag any of them sets.
	private static func merged(_ entries: [AddressBookEntry]) -> AddressBookEntry? {
		guard entries.count > 1 else { return entries.first }

		var mixedEntry = AddressBookEntry(entryType: .mixed)
		mixedEntry.parentEntries = entries

		for flag in AddressBookEntry.flags {
			mixedEntry[keyPath: flag.path] = entries.contains { $0[keyPath: flag.path] }
		}

		return mixedEntry
	}
}
