// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Address book match cache")
struct AddressBookMatchCacheTests {
	@Test("One matching entry is returned with the flags it was configured with")
	func singleMatchingEntryIsReturned() throws {
		let session = makeSession(ignoreList: [[
			"entryType": AddressBookEntryKind.ignore.rawValue as NSNumber,
			"hostmask": "nick!*@example.com" as NSString,
			"ignorePrivateMessages": true as NSNumber,
		]])
		let cache = AddressBookMatchCache()
		let match = try #require(cache.findAddressBookEntry(
			forHostmask: "Nick!user@example.com",
			in: session.config.ignoreList,
			caseMapping: .rfc1459
		))

		#expect(match.entryType == .ignore)
		#expect(match.ignorePrivateMessages)
		#expect(cache.findIgnores(forHostmask: "Nick!user@example.com", in: session.config.ignoreList, caseMapping: .rfc1459).count == 1)
	}

	@Test("Entries that match the same hostmask are merged into one mixed entry")
	func multipleMatchesAreMerged() throws {
		let session = makeSession(ignoreList: [
			[
				"entryType": AddressBookEntryKind.ignore.rawValue as NSNumber,
				"hostmask": "*!user@example.com" as NSString,
				"ignorePrivateMessages": true as NSNumber,
			],
			[
				"entryType": AddressBookEntryKind.ignore.rawValue as NSNumber,
				"hostmask": "nick!*@example.com" as NSString,
				"ignorePublicMessages": true as NSNumber,
			],
		])
		let cache = AddressBookMatchCache()
		let hostmask = "nick!user@example.com"
		let match = try #require(cache.findAddressBookEntry(forHostmask: hostmask, in: session.config.ignoreList, caseMapping: .rfc1459))

		#expect(match.entryType == .mixed)
		#expect(match.parentEntries?.count == 2)
		#expect(match.ignorePrivateMessages)
		#expect(match.ignorePublicMessages)
		#expect(cache.findIgnores(forHostmask: hostmask, in: session.config.ignoreList, caseMapping: .rfc1459).count == 2)
		#expect(match == cache.findAddressBookEntry(forHostmask: hostmask, in: session.config.ignoreList, caseMapping: .rfc1459))
	}

	@Test("A hostmask nothing matches yields no entry and no ignores")
	func absentMatchReturnsNilAndNoIgnores() {
		let session = makeSession(ignoreList: [[
			"entryType": AddressBookEntryKind.ignore.rawValue as NSNumber,
			"hostmask": "nick!*@example.com" as NSString,
		]])
		let cache = AddressBookMatchCache()
		let hostmask = "someone!user@elsewhere.test"

		#expect(cache.findAddressBookEntry(forHostmask: hostmask, in: session.config.ignoreList, caseMapping: .rfc1459) == nil)
		#expect(cache.findIgnores(forHostmask: hostmask, in: session.config.ignoreList, caseMapping: .rfc1459).isEmpty)

		cache.clearCachedMatches(forHostmask: hostmask)
		cache.clearCachedMatches()
	}

	@Test("The casemapping of the lookup decides which nicknames are the same")
	func caseMappingDecidesTheMatch() {
		let cache = AddressBookMatchCache()
		let entries = [AddressBookEntry.newIgnoreEntry(forHostmask: "nick[x]!*@*")]
		let hostmask = "nick{x}!user@example.test"

		#expect(cache.findIgnores(forHostmask: hostmask, in: entries, caseMapping: .rfc1459).count == 1)
		#expect(cache.findIgnores(forHostmask: hostmask, in: entries, caseMapping: .ascii).isEmpty)
		#expect(cache.findIgnores(forHostmask: hostmask, in: entries, caseMapping: .rfc1459).count == 1)
	}

	@Test("A changed list is seen without clearing the cache")
	func changedListIsSeen() {
		let cache = AddressBookMatchCache()
		var entries = [AddressBookEntry.newIgnoreEntry(forHostmask: "alice!*@*")]
		let hostmask = "bob!user@example.test"
		#expect(cache.findIgnores(forHostmask: hostmask, in: entries, caseMapping: .rfc1459).isEmpty)

		entries[0].hostmask = "bob!*@*"
		#expect(cache.findIgnores(forHostmask: hostmask, in: entries, caseMapping: .rfc1459).count == 1)
		#expect(cache.findIgnores(forHostmask: hostmask, in: [], caseMapping: .rfc1459).isEmpty)
	}

	private func makeSession(ignoreList: [[String: AnyObject]]) -> TestServerSession {
		TestServerSession(configDictionary: ["ignoreList": ignoreList])
	}
}
