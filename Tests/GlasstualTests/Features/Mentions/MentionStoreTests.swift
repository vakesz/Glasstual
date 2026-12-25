// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Mention store")
struct MentionStoreTests {
	private let fixture: MentionsFixture
	private let store: MentionStore

	init() throws {
		fixture = try MentionsFixture()
		store = MentionStore(fileURL: fixture.fileURL)
	}

	@Test("Every field of a mention comes back")
	func roundTrip() async throws {
		let records = [
			MentionsFixture.record("hello", messageIdentifier: "msg-1", at: 1_700_000_000.123),
			MentionsFixture.record("without an identifier"),
		]

		try await store.save(records)

		#expect(await store.load() == records)
	}

	@Test("The names in the file are fixed")
	func storedNames() async throws {
		try await store.save([MentionsFixture.record("hello", messageIdentifier: "msg-1")])

		var format = PropertyListSerialization.PropertyListFormat.xml
		let contents = try PropertyListSerialization.propertyList(
			from: Data(contentsOf: fixture.fileURL), format: &format
		)
		let file = try #require(contents as? [String: Any])
		let mention = try #require((file["mentions"] as? [[String: Any]])?.first)

		#expect(format == .binary)
		#expect(Set(file.keys) == ["version", "mentions"])
		#expect(file["version"] as? Int == 1)
		#expect(Set(mention.keys) == [
			"lineIdentifier", "messageIdentifier", "serverIdentifier", "conversationIdentifier", "networkName",
			"conversationName", "nickname", "text", "date",
		])
	}

	@Test("Saving an empty list leaves no file")
	func emptyListHasNoFile() async throws {
		try await store.save([])
		#expect(try fixture.files().isEmpty)

		try await store.save([MentionsFixture.record("hello")])
		try await store.save([])
		#expect(try fixture.files().isEmpty)
		#expect(await store.load().isEmpty)
	}

	@Test("A damaged file, or one a newer build wrote, is deleted and a new one started", arguments: [false, true])
	func unreadableFileIsDeleted(isNewer: Bool) async throws {
		let encoder = PropertyListEncoder()
		let unreadable = isNewer
			? try encoder.encode(MentionFile(version: 2, mentions: [MentionsFixture.record("newer")]))
			: Data("not a property list".utf8)
		try unreadable.write(to: fixture.fileURL)

		#expect(await store.load().isEmpty)
		#expect(try fixture.files().isEmpty)

		let record = MentionsFixture.record("hello")
		try await store.save([record])
		#expect(await store.load() == [record])
	}

	@Test("With no place to keep it, nothing is read or written")
	func withoutAFile() async throws {
		let store = MentionStore(fileURL: nil)

		try await store.save([MentionsFixture.record("hello")])

		#expect(await store.load().isEmpty)
	}
}
