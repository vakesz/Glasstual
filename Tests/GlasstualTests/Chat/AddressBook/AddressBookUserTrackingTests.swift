// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Address book user tracking")
struct AddressBookUserTrackingTests {
	private let tracker: AddressBookUserTrackingContainer

	init() {
		tracker = AddressBookUserTrackingContainer()
	}

	private func trackingEntry(forNickname nickname: String) -> AddressBookEntry {
		var entry = AddressBookEntry.newUserTrackingEntry()
		entry.hostmask = nickname
		return entry
	}

	private func loggedInSession(tracking nicknames: [String]) -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.config.ignoreList = nicknames.map(trackingEntry(forNickname:))
		session.markAsLoggedIn()
		return session
	}

	@Test("Tracking matches without regard to case but keeps the nickname as added")
	func trackingIsCaseInsensitiveAndPreservesOriginalNickname() {
		let session = loggedInSession(tracking: ["Alice", "ALICE"])
		let tracker = session.trackedUsers

		session.populateISONTrackedUsersList()

		#expect(tracker.trackedUsers.count == 1)
		#expect(tracker.trackedUsers["Alice"] != nil)
		#expect(tracker.status(ofUser: "alice") == .notAvailable)

		tracker.status(ofTrackedNickname: "aLiCe", changedTo: .available)

		#expect(tracker.status(ofUser: "ALICE") == .available)
		#expect(tracker.trackedUsers["Alice"] == true)
	}

	@Test("Signing on adds an untracked user but signing off does not")
	func signedOnAddsUnknownUserButSignedOffDoesNot() {
		tracker.status(ofTrackedNickname: "new-user", changedTo: .signedOn)
		tracker.status(ofTrackedNickname: "absent", changedTo: .signedOff)

		#expect(tracker.status(ofUser: "NEW-USER") == .available)
		#expect(tracker.status(ofUser: "absent") == .unknown)
	}

	@Test("Respelling a tracked nickname keeps it, and removing the rule forgets it")
	func removalFollowsTheRules() {
		let session = loggedInSession(tracking: ["Alice"])
		session.populateISONTrackedUsersList()
		session.config.ignoreList = [trackingEntry(forNickname: "ALICE")]
		session.populateISONTrackedUsersList()
		#expect(session.trackedUsers.status(ofUser: "Alice") == .notAvailable)

		session.config.ignoreList = []
		session.populateISONTrackedUsersList()

		#expect(session.trackedUsers.trackedUsers.isEmpty)
		#expect(session.trackedUsers.status(ofUser: "Alice") == .unknown)
	}

	@Test("Clearing leaves nobody tracked")
	func clearRemovesAllUsers() {
		tracker.addTrackedUser(canonical: "Alice")
		tracker.addTrackedUser(canonical: "Bob")

		tracker.clearTrackedUsers()

		#expect(tracker.status(ofUser: "Alice") == .unknown)
		#expect(tracker.trackedUsers.isEmpty)
	}

	@Test("A tracked user who is also muted still signs on")
	func mixedMatchStillRecordsSignOn() throws {
		let session = loggedInSession(tracking: ["bob"])
		var mute = AddressBookEntry.newIgnoreEntry(forHostmask: "bob!*@*")
		mute.muteMessages = true
		session.config.ignoreList.append(mute)
		session.populateISONTrackedUsersList()
		#expect(session.trackedUsers.status(ofUser: "bob") == .notAvailable)

		let message = try #require(Message(line: ":bob!u@h JOIN #room", on: session))
		let match = session.findAddressBookEntry(forHostmask: "bob!u@h")
		#expect(match?.entryType == .mixed)

		let entry = try #require(match)
		session.updateUserTrackingStatus(for: entry, message: message)

		#expect(session.trackedUsers.status(ofUser: "bob") == .available)
	}

	@Test("A session with no channels has no WHO batch to send")
	func whoBatchPolicyReturnsNoRangeForAnEmptyChannelList() {
		#expect(UserTrackingWhoBatchPolicy.indexRange(startingAt: 0, conversationCount: 0) == nil)
	}

	@Test("A start index that no longer names a channel wraps to the first one")
	func whoBatchPolicyWrapsAStaleStartIndex() {
		#expect(UserTrackingWhoBatchPolicy.indexRange(startingAt: 20, conversationCount: 3) == 0 ... 2)
	}

	/// The legacy scheduler walks the starting channel plus four more.
	@Test("A WHO batch spans five channels from the start index")
	func whoBatchPolicyPreservesLegacyFiveChannelWindow() {
		#expect(UserTrackingWhoBatchPolicy.indexRange(startingAt: 2, conversationCount: 10) == 2 ... 6)
	}
}
