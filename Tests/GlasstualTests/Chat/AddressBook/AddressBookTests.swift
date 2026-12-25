// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("Address book matching")
struct AddressBookTests {
	@Test("A regular expression character in a hostmask matches itself")
	func ignoreEntryTreatsRegularExpressionCharactersLiterally() {
		let entry = AddressBookEntry
			.newIgnoreEntry(forHostmask: "nick[1]!*@example.com")

		#expect(matches(entry, "NICK[1]!user@example.com"))
		#expect(matches(entry, "nick1!user@example.com") == false)
	}

	@Test("IRC wildcards are honoured and the match is anchored at both ends")
	func ignoreEntrySupportsIRCWildcardsAndAnchorsTheMatch() {
		let entry = AddressBookEntry
			.newIgnoreEntry(forHostmask: "n?ck!*@*.example")

		#expect(matches(entry, "nick!user@irc.example"))
		#expect(matches(entry, "prefix-nick!user@irc.example") == false)
		#expect(matches(entry, "noock!user@irc.example") == false)
	}

	@Test("A tracking entry takes its nickname from the hostmask and matches the whole mask")
	func userTrackingEntryDerivesNicknameAndMatchesFullHostmask() {
		var entry = AddressBookEntry.newUserTrackingEntry()

		entry.hostmask = "Alice"

		#expect(entry.trackingNickname == "Alice")
		#expect(matches(entry, "alice!user@example.com"))
		#expect(matches(entry, "alice") == false)
	}

	@Test("A mixed entry names nobody and matches nothing")
	func mixedEntryMatchesNothing() {
		var entry = AddressBookEntry.newIgnoreEntry()

		entry.entryType = .mixed

		#expect(entry.trackingNickname == nil)
		#expect(matches(entry, "") == false)
	}

	private func matches(_ entry: AddressBookEntry, _ hostmask: String) -> Bool {
		AddressBookEntryMatcher(entryType: entry.entryType, hostmask: entry.hostmask).matches(hostmask: hostmask)
	}
}
