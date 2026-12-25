// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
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
		let tracker = session.presence

		tracker.updateTracking()

		#expect(tracker.trackedUsers.count == 1)
		#expect(tracker.trackedUsers["Alice"] != nil)
		#expect(tracker.status(ofUser: "alice") == .notAvailable)

		tracker.setTracked("aLiCe", status: .available, notify: false)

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
		session.presence.updateTracking()
		session.config.ignoreList = [trackingEntry(forNickname: "ALICE")]
		session.presence.updateTracking()
		#expect(session.presence.status(ofUser: "Alice") == .notAvailable)

		session.config.ignoreList = []
		session.presence.updateTracking()

		#expect(session.presence.trackedUsers.isEmpty)
		#expect(session.presence.status(ofUser: "Alice") == .unknown)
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
		session.presence.updateTracking()
		#expect(session.presence.status(ofUser: "bob") == .notAvailable)

		let message = try #require(Message(line: ":bob!u@h JOIN #room", on: session))
		let match = session.findAddressBookEntry(forHostmask: "bob!u@h")
		#expect(match?.entryType == .mixed)

		let entry = try #require(match)
		session.presence.updateStatus(for: entry, message: message)

		#expect(session.presence.status(ofUser: "bob") == .available)
	}

	/// A batch is the starting channel plus four more; a start index that no
	/// longer names a channel wraps to the first one.
	@Test("A WHO batch spans five channels from the start index", arguments: [
		WhoBatchCase(start: 0, count: 0, range: nil),
		WhoBatchCase(start: 20, count: 3, range: 0 ... 2),
		WhoBatchCase(start: 2, count: 10, range: 2 ... 6),
	])
	func whoBatchRange(_ batch: WhoBatchCase) {
		#expect(UserTrackingWhoBatchPolicy.indexRange(
			startingAt: batch.start,
			conversationCount: batch.count
		) == batch.range)
	}

	struct WhoBatchCase {
		let start: Int
		let count: Int
		let range: ClosedRange<Int>?
	}
}
