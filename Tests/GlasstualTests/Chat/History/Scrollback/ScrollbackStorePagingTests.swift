import Foundation
@testable import Glasstual
import Testing

@Suite("Scrollback store paging")
struct ScrollbackStorePagingTests {
	@Test("The real store distinguishes an unavailable database, missing cursor and exhausted page")
	func typedStoreFetchDistinguishesOutcomes() async throws {
		let harness = try ScrollbackStoreHarness()
		let newest = ScrollbackFetchRequest(viewIdentifier: "history",
		                                    kind: .rowPage(before: nil, fetchLimit: 10, limitToDate: nil))
		switch await harness.fetchOutcome(newest) {
		case .failed(.unavailable): break
		default: Issue.record("Unopened history was reported as exhaustion")
		}
		#expect(await harness.openDatabase())
		switch await harness.fetchOutcome(newest) {
		case let .page(entries): #expect(entries.isEmpty)
		default: Issue.record("An empty store did not return a successful page")
		}
		let anchor = ScrollbackStoreHarness.entry("anchor", date: 100)
		await harness.write(anchor)
		let older = ScrollbackFetchRequest(
			viewIdentifier: "history",
			kind: .before(uniqueIdentifier: anchor.uniqueIdentifier, fetchLimit: 10, limitToDate: nil)
		)
		switch await harness.fetchOutcome(older) {
		case let .page(entries): #expect(entries.isEmpty)
		default: Issue.record("A valid oldest cursor did not prove exhaustion")
		}
		await harness.forgetView("history")
		switch await harness.fetchOutcome(older) {
		case .failed(.missingCursor): break
		default: Issue.record("A forgotten cursor was reported as exhaustion")
		}
		await harness.close()
		switch await harness.fetchOutcome(newest) {
		case .failed(.unavailable): break
		default: Issue.record("Closed history was reported as exhaustion")
		}
		await harness.shutdown()
	}

	@Test("Tied timestamps paginate chronologically in pending and gapped persisted rows", arguments: [false, true])
	func chronologicalKeysetPagesVisitEachRowOnce(persisted: Bool) async throws {
		let harness = try ScrollbackStoreHarness()
		let dates: [TimeInterval] = [300, 100, 200, 200, 100, 300, 200]
		let entries = dates.enumerated().map { ScrollbackStoreHarness.entry("line \($0.offset)", date: $0.element) }
		if persisted {
			try await harness.seed(entries.enumerated().map { (UInt($0.offset * 10 + 1), $0.element) })
		}
		#expect(await harness.openDatabase())
		if persisted == false {
			for entry in entries {
				await harness.write(entry)
			}
		}

		let expected = [1, 4, 2, 3, 6, 0, 5].map { entries[$0].uniqueIdentifier }
		let newestFirst = await harness.fetch(inView: "history", limit: 100)
		#expect(newestFirst.map(\.uniqueIdentifier) == Array(expected.reversed()))
		var page = await Array(harness.fetch(inView: "history", limit: 2).reversed())
		var visited = page.map(\.uniqueIdentifier)
		for _ in 0 ..< entries.count {
			guard let anchor = page.first?.uniqueIdentifier else { break }
			page = await harness.fetch(inView: "history", before: anchor, limit: 2)
			visited.insert(contentsOf: page.map(\.uniqueIdentifier), at: 0)
		}
		#expect(page.isEmpty)
		#expect(visited == expected)
		#expect(Set(visited).count == entries.count)

		let limited = await harness.fetch(
			inView: "history", before: entries[5].uniqueIdentifier, limit: 2,
			limitToDate: Date(timeIntervalSince1970: 200)
		)
		#expect(limited.map(\.uniqueIdentifier) == [entries[1], entries[4]].map(\.uniqueIdentifier))
		#expect(await harness.fetch(inView: "history", before: entries[1].uniqueIdentifier).isEmpty)
		#expect(await harness.fetch(inView: "history", before: "missing").isEmpty)
		#expect(await harness.fetch(inView: "history", before: entries[5].uniqueIdentifier, limit: 0).isEmpty)
		await harness.shutdown()
	}

	@Test("Persisted duplicate insertion IDs stay intact and use line identity to break ties")
	func duplicateInsertionIdentifiersRemainUnchangedAcrossReopens() async throws {
		let harness = try ScrollbackStoreHarness()
		let entries = (0 ..< 4).map { ScrollbackStoreHarness.entry("duplicate \($0)", date: 200) }
		try await harness.seed(entries.map { (7, $0) })
		let original = try await harness.persistedRows(inView: "history")
		let expected = original.map(\.entry.uniqueIdentifier)

		for _ in 0 ..< 2 {
			#expect(await harness.openDatabase())
			var page = await harness.fetch(inView: "history", limit: 1)
			var visited = page.map(\.uniqueIdentifier)
			for _ in 0 ..< entries.count {
				guard let anchor = page.first?.uniqueIdentifier else { break }
				page = await harness.fetch(inView: "history", before: anchor, limit: 1)
				visited.insert(contentsOf: page.map(\.uniqueIdentifier), at: 0)
			}
			#expect(page.isEmpty)
			#expect(visited == expected)
			await harness.close()
			let stored = try await harness.persistedRows(inView: "history")
			#expect(stored.map(\.identifier) == original.map(\.identifier))
			#expect(stored.map(\.entry.uniqueIdentifier) == expected)
			#expect(stored.map(\.entry.data) == original.map(\.entry.data))
			#expect(stored.map(\.entry.creationDate) == original.map(\.entry.creationDate))
			#expect(stored.map(\.entry.sessionIdentifier) == original.map(\.entry.sessionIdentifier))
		}

		#expect(await harness.openDatabase())
		await harness.write(ScrollbackStoreHarness.entry("appended", date: 100))
		await harness.close()
		#expect(try await harness.persistedRows(inView: "history").map(\.identifier) == [7, 7, 7, 7, 8])
		await harness.shutdown()
	}

	@Test("An ambiguous persisted line cursor leaves both rows intact")
	func duplicateLineIdentifiersDoNotChooseAnArbitraryAnchor() async throws {
		let harness = try ScrollbackStoreHarness()
		let line = ScrollbackStoreHarness.entry("same line", date: 200)
		try await harness.seed([(1, line), (2, line)])
		#expect(await harness.openDatabase())
		#expect(await harness.fetch(inView: "history").count == 2)
		#expect(await harness.fetch(inView: "history", before: line.uniqueIdentifier).isEmpty)
		await harness.close()
		let rows = try await harness.persistedRows(inView: "history")
		#expect(rows.map(\.identifier) == [1, 2])
		#expect(rows.map(\.entry.data) == [line.data, line.data])
		#expect(rows.map(\.entry.uniqueIdentifier) == [line.uniqueIdentifier, line.uniqueIdentifier])
		await harness.shutdown()
	}
}
