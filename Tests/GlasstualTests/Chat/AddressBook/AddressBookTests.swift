// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("Address book matching")
struct AddressBookTests {
	@Test("A lookup derives the tracking hostmask and both cache keys")
	func addressBookLookupDerivesTrackingHostmaskAndCacheKeys() {
		#expect(AddressBookLookupPolicy.trackingHostmask(forNickname: "Alice") == "Alice!*@*")
		#expect(
			AddressBookLookupPolicy.cacheKeys(forHostmask: "Alice!user@example.com") ==
				["Alice!user@example.com", "Alice!*@*"]
		)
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
