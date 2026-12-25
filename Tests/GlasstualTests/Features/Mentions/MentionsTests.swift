// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Mentions")
struct MentionsTests {
	private let fixture: MentionsFixture
	private let session = TestServerSession(configDictionary: ["connectionName": "Fixture"])

	init() throws {
		fixture = try MentionsFixture()
	}

	private func channel(_ name: String = "#chan") throws -> Conversation {
		try #require(session.findConversationOrCreate(name))
	}

	// MARK: - Recording

	@Test("A mention is listed at once and is there after a relaunch")
	func recordedMentionIsKept() async throws {
		let channel = try channel()
		let mentions = fixture.makeMentions()
		let line = MentionsFixture.line("hello me", messageIdentifier: "msg-1")

		mentions.recordMention(line, in: channel)
		#expect(mentions.records.map(\.text) == ["hello me"])
		await mentions.flush()

		let relaunched = fixture.makeMentions()
		relaunched.start()
		await relaunched.flush()
		let record = try #require(relaunched.records.first)
		#expect(relaunched.records.count == 1)
		#expect(record.lineIdentifier == line.uniqueIdentifier)
		#expect(record.messageIdentifier == "msg-1")
		#expect(record.serverIdentifier == session.uniqueIdentifier)
		#expect(record.conversationIdentifier == channel.uniqueIdentifier)
		#expect(record.networkName == "Fixture")
		#expect(record.conversationName == "#chan")
		#expect(record.nickname == "alice")
		#expect(record.date == line.receivedAt)
	}

	@Test("The newest mention is first, whatever order they arrive in")
	func newestFirst() throws {
		let channel = try channel()
		let mentions = fixture.makeMentions()

		for seconds in [200.0, 100, 300] {
			mentions.recordMention(MentionsFixture.line("\(Int(seconds))", at: seconds), in: channel)
		}

		#expect(mentions.records.map(\.text) == ["300", "200", "100"])
	}

	@Test("One message is listed once, also when the server replays it into a reopened conversation")
	func replayedMessageIsListedOnce() async throws {
		let stored = MentionsFixture.record(
			"hello", messageIdentifier: "msg-1", server: session.uniqueIdentifier,
			conversation: "an earlier identifier", named: "Alice"
		)
		let mentions = try await fixture.makeMentions(holding: [stored])
		let conversation = try channel("alice")

		mentions.recordMention(MentionsFixture.line("hello", messageIdentifier: "msg-1"), in: conversation)
		let other = MentionsFixture.line("again")
		mentions.recordMention(other, in: conversation)
		mentions.recordMention(other, in: conversation)

		#expect(mentions.records.map(\.text).sorted() == ["again", "hello"])
		await mentions.flush()
	}

	@Test("A burst waits to be one write, and quitting does not wait")
	func additionsWaitForTheInterval() async throws {
		let mentions = try await fixture.makeMentions(holding: [MentionsFixture.record("stored")])
		try mentions.recordMention(MentionsFixture.line("new", at: 200), in: channel())
		await Task.yield()
		#expect(await fixture.storedText() == ["stored"])

		await mentions.flush()

		#expect(await fixture.storedText() == ["new", "stored"])
	}

	@Test("A mention is saved without quitting once the interval passes")
	func additionsAreSavedAfterTheInterval() async throws {
		let mentions = fixture.makeMentions(writeInterval: .milliseconds(1))

		try mentions.recordMention(MentionsFixture.line("hello"), in: channel())

		try await Eventually.untilResolved("the mention to be saved") { await fixture.storedText() == ["hello"] }
		await mentions.flush()
	}

	// MARK: - What is never written

	@Test("A direct chat, the console and an encrypted message are not listed")
	func privateSourcesAreNotListed() async throws {
		let mentions = fixture.makeMentions()
		for type in [ConversationKind.directChat, .console] {
			let conversation = Conversation(config: ConversationConfig(name: "alice", type: type))
			conversation.associatedSession = session
			mentions.recordMention(MentionsFixture.line("private"), in: conversation)
		}
		var encrypted = MentionsFixture.line("secret")
		encrypted.isEncrypted = true
		try mentions.recordMention(encrypted, in: channel())

		#expect(mentions.records.isEmpty)
		await mentions.flush()
		#expect(try fixture.files().isEmpty)
	}

	@Test("A spoiler stays covered, in the list and on disk", arguments: [
		"me: \u{03}01,01the butler\u{03} did it",
		"me: \u{03}4,4the butler\u{03} did it",
		"me: \u{04}FF0000,FF0000the butler\u{04} did it",
	])
	func spoilersAreMasked(body: String) async throws {
		let mentions = fixture.makeMentions()

		try mentions.recordMention(MentionsFixture.line(body), in: channel())
		await mentions.flush()

		#expect(mentions.records.map(\.text) == ["me: ███ ██████ did it"])
		#expect(await fixture.storedText() == ["me: ███ ██████ did it"])
		let contents = try Data(contentsOf: fixture.fileURL)
		#expect(contents.range(of: Data("butler".utf8)) == nil)
		#expect(contents.range(of: Data("butler".data(using: .utf16BigEndian) ?? Data())) == nil)
	}

	@Test("Formatting is dropped, an action starts with its sender, and a long text is cut")
	func textIsReadable() throws {
		let channel = try channel()
		let mentions = fixture.makeMentions()
		mentions.recordMention(MentionsFixture.line("\u{02}bold\u{02} and \u{03}4red\u{03}", at: 1), in: channel)
		var action = MentionsFixture.line("waves at me", at: 2)
		action.lineType = .action
		mentions.recordMention(action, in: channel)
		mentions.recordMention(MentionsFixture.line(String(repeating: "a", count: 5000), at: 3), in: channel)

		#expect(mentions.records.last?.text == "bold and red")
		#expect(mentions.records.dropFirst().first?.text == "alice waves at me")
		#expect(mentions.records.first?.text.count == MentionRecord.maximumTextLength)
	}

	// MARK: - Removal

	private nonisolated static let removals: [MentionRemoval] = [
		.message(identifier: "gone", server: "server"),
		.conversation(identifier: "conversation", name: "#chan", server: "server"),
		.server("server"),
		.everything,
	]

	/// One mention every removal covers, and one only clearing everything does.
	private static let records = [
		MentionsFixture.record("removed", messageIdentifier: "gone", at: 200),
		MentionsFixture.record("other server", messageIdentifier: "gone", server: "other", at: 100),
	]

	private static func remaining(after removal: MentionRemoval) -> [String] {
		removal == .everything ? [] : ["other server"]
	}

	@Test("A removal reaches the file without waiting for the interval", arguments: Self.removals)
	func removalIsWrittenAtOnce(_ removal: MentionRemoval) async throws {
		let mentions = try await fixture.makeMentions(holding: Self.records)
		// An addition is already waiting out the interval when the removal comes.
		try mentions.recordMention(MentionsFixture.line("waiting", at: 50), in: channel())

		mentions.remove(removal)

		let expected = removal == .everything ? [] : Self.remaining(after: removal) + ["waiting"]
		#expect(mentions.records.map(\.text) == expected)
		try await Eventually.untilResolved("the removal to be saved") { await fixture.storedText() == expected }
	}

	@Test("A removal that comes before the saved list is read is applied to it", arguments: Self.removals)
	func removalBeforeLoading(_ removal: MentionRemoval) async throws {
		try await fixture.store(Self.records)
		let mentions = fixture.makeMentions()

		// No suspension since the read was asked for: nothing is loaded yet.
		mentions.start()
		mentions.remove(removal)
		#expect(mentions.records.isEmpty)
		await mentions.flush()

		#expect(mentions.records.map(\.text) == Self.remaining(after: removal))
		#expect(await fixture.storedText() == Self.remaining(after: removal))
	}

	@Test("A removal takes only what it names")
	func removalScope() {
		let record = MentionsFixture.record("hello", messageIdentifier: "msg-1")

		#expect(MentionRemoval.message(identifier: "msg-2", server: "server").covers(record) == false)
		#expect(MentionRemoval.message(identifier: "msg-1", server: "other").covers(record) == false)
		#expect(MentionRemoval.message(identifier: "", server: "server").covers(MentionsFixture.record("x")) == false)
		#expect(MentionRemoval.conversation(identifier: "x", name: "#other", server: "server").covers(record) == false)
		#expect(MentionRemoval.conversation(identifier: "x", name: "#chan", server: "other").covers(record) == false)
		#expect(MentionRemoval.conversation(identifier: "x", name: "#CHAN", server: "server").covers(record))
		#expect(MentionRemoval.conversation(identifier: "conversation", name: "#new", server: "server").covers(record))
		#expect(MentionRemoval.server("other").covers(record) == false)
	}

	@Test("Clearing everything also deletes a file set aside as unreadable")
	func clearingDeletesTheFileSetAside() async throws {
		try Data("not a property list".utf8).write(to: fixture.fileURL)
		let mentions = fixture.makeMentions()
		mentions.start()
		await mentions.flush()
		#expect(try fixture.files() == ["Mentions.unreadable.plist"])

		mentions.remove(.everything)
		await mentions.flush()

		#expect(try fixture.files().isEmpty)
	}

	// MARK: - The setting

	@Test("Turning the setting off deletes the list and every file of it")
	func settingTurnedOff() async throws {
		let setAside = fixture.directory.appendingPathComponent("Mentions.unreadable.plist")
		try Data("text".utf8).write(to: setAside)
		let mentions = try await fixture.makeMentions(holding: Self.records)

		fixture.isKept = false
		mentions.settingDidChange()
		#expect(mentions.records.isEmpty)
		try mentions.recordMention(MentionsFixture.line("hello"), in: channel())
		#expect(mentions.records.isEmpty)
		await mentions.flush()

		#expect(try fixture.files().isEmpty)
	}

	@Test("With the setting turned off while the application was not running, launching deletes the file")
	func settingOffAtLaunch() async throws {
		try await fixture.store(Self.records)
		fixture.isKept = false
		let mentions = fixture.makeMentions()

		mentions.start()
		await mentions.flush()

		#expect(mentions.records.isEmpty)
		#expect(try fixture.files().isEmpty)
	}

	@Test("A setting that is on, or turned back on, changes nothing by itself")
	func settingTurnedOn() async throws {
		let mentions = try await fixture.makeMentions(holding: Self.records)

		mentions.settingDidChange()
		await mentions.flush()

		#expect(await fixture.storedRecords() == Self.records)
	}

	// MARK: - The limit

	@Test("Past the limit the oldest mention goes, and one older than all of them is not added")
	func limit() async throws {
		let full = (0 ..< Mentions.limit).map { MentionsFixture.record("\($0)", at: 10000 - Double($0)) }
		let mentions = try await fixture.makeMentions(holding: full)
		let channel = try channel()

		mentions.recordMention(MentionsFixture.line("older", at: 1), in: channel)
		#expect(mentions.records == full)

		mentions.recordMention(MentionsFixture.line("newest", at: 20000), in: channel)
		await mentions.flush()

		let stored = await fixture.storedText()
		#expect(stored.count == Mentions.limit)
		#expect(stored.first == "newest")
		#expect(stored.last == "\(Mentions.limit - 2)")
	}

	@Test("A saved list past the limit is cut when it is read, on disk too")
	func limitWhenReading() async throws {
		let records = (0 ..< Mentions.limit + 5).map { MentionsFixture.record("\($0)", at: 10000 - Double($0)) }

		let mentions = try await fixture.makeMentions(holding: records)

		#expect(mentions.records == Array(records.prefix(Mentions.limit)))
		#expect(await fixture.storedRecords().count == Mentions.limit)
	}

	// MARK: - Failure

	@Test("A failed save is reported and tried again")
	func failedSave() async throws {
		let mentions = try await fixture.makeMentions(holding: Self.records)
		try fixture.setDirectoryIsWritable(false)

		mentions.remove(.everything)
		await mentions.flush()
		#expect(mentions.savingFailed)
		#expect(mentions.records.isEmpty)
		#expect(await fixture.storedText().isEmpty == false)

		try fixture.setDirectoryIsWritable(true)
		await mentions.flush()

		#expect(mentions.savingFailed == false)
		#expect(try fixture.files().isEmpty)
	}
}
