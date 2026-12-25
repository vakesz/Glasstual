// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Mentions window")
struct MentionsModelTests {
	/// What the model is told about the application, and what it asked for.
	private final class Application {
		var servers = [MentionServer(id: "libera", name: "Libera"), MentionServer(id: "oftc", name: "OFTC")]
		var missingConversations: Set<String> = []
		var outcome = MentionRevealOutcome.shown
		var revealed: [String] = []
	}

	private static let records = [
		MentionsFixture.record(
			"release is ready", by: "alice", server: "libera", network: "Libera", conversation: "swift", named: "#swift", at: 300
		),
		MentionsFixture.record(
			"Café at noon?", by: "Bob", server: "oftc", network: "OFTC", conversation: "bob", named: "bob", at: 200
		),
		MentionsFixture.record(
			"tests are green", by: "carol", server: "removed", network: "Old", conversation: "ci", named: "#ci", at: 100
		),
	]

	private let fixture: MentionsFixture
	private let mentions: Mentions
	private let application = Application()
	private let model: MentionsModel

	init() async throws {
		fixture = try MentionsFixture()
		mentions = try await fixture.makeMentions(holding: Self.records)
		model = MentionsModel(dependencies: MentionsDependencies(
			mentions: mentions,
			servers: { [application] in application.servers },
			conversationExists: { [application] in
				application.missingConversations.contains($0.conversationIdentifier) == false
			},
			reveal: { [application] in
				application.revealed.append($0.text)
				return application.outcome
			}
		))
		model.refresh()
	}

	private var shown: [String] {
		model.rows.map(\.record.nickname)
	}

	@Test("Mentions of every server are listed, newest first, until the order is changed")
	func order() {
		#expect(shown == ["alice", "Bob", "carol"])

		model.sortOrder = [KeyPathComparator(\.record.date, order: .forward)]

		#expect(shown == ["carol", "Bob", "alice"])
	}

	@Test("Opening for a server shows only its mentions, and drops an earlier search")
	func showServer() {
		model.searchText = "release"

		model.show(server: "oftc")
		#expect(shown == ["Bob"])
		#expect(model.searchText.isEmpty)
		#expect(model.filteredServerName == "OFTC")

		model.show(server: nil)
		#expect(shown.count == 3)
		#expect(model.filteredServerName == nil)
	}

	@Test("The filter offers every server there is, and those only a mention still names")
	func servers() {
		#expect(model.servers == application.servers + [MentionServer(id: "removed", name: "Old")])
	}

	@Test("A search looks in the text, the sender and the conversation, whatever the case and accents", arguments: [
		("READY", ["alice"]), ("cafe", ["Bob"]), (" bob ", ["Bob"]), ("#ci", ["carol"]), ("nothing", []),
		("", ["alice", "Bob", "carol"]),
	])
	func search(_ text: String, _ expected: [String]) {
		model.searchText = text

		#expect(shown == expected)
	}

	@Test("A mention that arrives while the window is open is shown after a refresh")
	func newMention() throws {
		let session = TestServerSession()
		let revision = model.revision

		try mentions.recordMention(
			MentionsFixture.line("new", by: "dave", at: 400), in: #require(session.findConversationOrCreate("#chan"))
		)
		#expect(model.revision != revision)
		model.refresh()

		#expect(shown == ["dave", "alice", "Bob", "carol"])
	}

	@Test("Clearing takes the server shown, whatever the search, or everything")
	func clear() async {
		model.show(server: "libera")
		model.searchText = "nothing"
		#expect(model.rows.isEmpty)
		#expect(model.canClear)

		model.clear()
		#expect(model.canClear == false)
		#expect(mentions.records.map(\.nickname) == ["Bob", "carol"])

		model.show(server: nil)
		model.selection = Set(model.rows.map(\.id))
		model.clear()
		#expect(model.rows.isEmpty)
		#expect(model.selection.isEmpty)
		await mentions.flush()
		#expect(fixture.storedRecords().isEmpty)
	}

	@Test("Copied rows are one item in the order shown, with the time written out")
	func copy() throws {
		#expect(model.selectedCopyItems.isEmpty)
		model.selection = Set(model.rows.prefix(2).map(\.id))

		let lines = try #require(model.selectedCopyItems.first).components(separatedBy: "\n")

		#expect(model.selectedCopyItems.count == 1)
		#expect(lines == [
			"\(Self.records[0].date.formatted(date: .abbreviated, time: .shortened))\tLibera\t#swift\talice\trelease is ready",
			"\(Self.records[1].date.formatted(date: .abbreviated, time: .shortened))\tOFTC\tbob\tBob\tCafé at noon?",
		])
	}

	@Test("The time shown follows the clock it is given")
	func timeLabel() throws {
		let row = try #require(model.rows.first)

		#expect(
			row.timeLabel(relativeTo: row.record.date.addingTimeInterval(120))
				!= row.timeLabel(relativeTo: row.record.date.addingTimeInterval(3600))
		)
		// The table counts from the start of the minute.
		#expect(
			row.timeLabel(relativeTo: row.record.date.addingTimeInterval(-40))
				== row.timeLabel(relativeTo: row.record.date)
		)
	}

	@Test("Opening a mention that cannot be shown says why, and one that can does not", arguments: [
		MentionRevealOutcome.messageMissing, .conversationMissing,
	])
	func open(_ failure: MentionRevealOutcome) async throws {
		let row = try #require(model.rows.first)

		application.outcome = failure
		await model.open(rowWithID: row.id)
		#expect(model.revealFailure == failure)

		application.outcome = .shown
		await model.open(rowWithID: row.id)
		#expect(model.revealFailure == nil)
		#expect(application.revealed == ["release is ready", "release is ready"])
	}

	@Test("A row knows when its conversation is gone")
	func missingConversation() {
		application.missingConversations = ["bob"]

		model.refresh()

		#expect(model.rows.map(\.conversationExists) == [true, false, true])
	}
}
