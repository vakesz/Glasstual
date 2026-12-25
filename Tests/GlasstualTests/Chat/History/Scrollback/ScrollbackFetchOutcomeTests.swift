// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
@testable import Glasstual
import Testing

private final nonisolated class RefusingScrollbackReadStore: NSIncrementalStore { // nonisolated: immutable
	static let storeType = "RefusingScrollbackReadStore"

	override var type: String {
		Self.storeType
	}

	override func loadMetadata() throws {
		metadata = [NSStoreUUIDKey: UUID().uuidString, NSStoreTypeKey: Self.storeType]
	}

	override func execute(_ request: NSPersistentStoreRequest, with _: NSManagedObjectContext?) throws -> Any {
		if request is NSSaveChangesRequest {
			return [Any]()
		}
		throw CocoaError(.fileReadNoPermission)
	}
}

// Serialized: the cases register a store class in the process-wide Core Data registry.
@MainActor
@Suite("Typed scrollback fetch outcomes", .serialized)
struct ScrollbackFetchOutcomeTests {
	@Test("Core Data read errors never become successful empty pages", arguments: [false, true])
	func databaseReadOutcome(failing: Bool) async throws {
		NSPersistentStoreCoordinator.registerStoreClass(RefusingScrollbackReadStore.self,
		                                                forStoreType: RefusingScrollbackReadStore.storeType)
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		try await context.perform {
			let model = try ScrollbackModelVersions.load().current
			let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
			// Custom stores need a URL; only the in-memory store supports nil here.
			let storeURL = try #require(URL(string: "scrollback-read-failure://fixture/\(UUID().uuidString)"))
			_ = try coordinator.addPersistentStore(
				ofType: failing ? RefusingScrollbackReadStore.storeType : NSInMemoryStoreType,
				configurationName: nil,
				at: failing ? storeURL : nil,
				options: nil
			)
			context.persistentStoreCoordinator = coordinator
			let result = ScrollbackQueries.fetchRowPage(
				in: context, viewIdentifier: "view", before: nil, fetchLimit: 10, limitToDate: nil
			)
			if failing {
				guard case let .failed(.read(reason)) = result else {
					Issue.record("Core Data read failure was classified as exhaustion")
					return
				}
				#expect(reason == CocoaError(.fileReadNoPermission).localizedDescription)
				let older = ScrollbackQueries.fetchOutcome(
					in: context, viewIdentifier: "view", before: "unreadable-cursor", fetchLimit: 10, limitToDate: nil
				)
				guard case let .failed(.read(olderReason)) = older else {
					Issue.record("The failed cursor lookup was classified as exhaustion")
					return
				}
				#expect(olderReason == reason)
				#expect(ScrollbackQueries.fetchRowPage(
					in: context, viewIdentifier: "view", before: nil, fetchLimit: 10, limitToDate: nil
				).entries.isEmpty)
				return
			}
			guard case let .page(entries) = result else {
				Issue.record("An empty readable store was classified as failure")
				return
			}
			#expect(entries.isEmpty)
			let entry = ScrollbackEntry(lineData: Data(), uniqueIdentifier: "anchor", viewIdentifier: "view",
			                            sessionIdentifier: 1, creationDate: 1)
			ScrollbackQueries.insert(entry, in: context, entryIdentifier: 1)
			let oldest = ScrollbackQueries.fetchOutcome(in: context, viewIdentifier: "view", before: "anchor",
			                                            fetchLimit: 10, limitToDate: nil)
			guard case let .page(older) = oldest else {
				Issue.record("The oldest valid cursor did not prove exhaustion")
				return
			}
			#expect(older.isEmpty)
			let missing = ScrollbackQueries.fetchOutcome(in: context, viewIdentifier: "view", before: "missing",
			                                             fetchLimit: 10, limitToDate: nil)
			guard case .failed(.missingCursor) = missing else {
				Issue.record("A missing cursor was classified as exhaustion")
				return
			}
			ScrollbackQueries.insert(entry, in: context, entryIdentifier: 2)
			let duplicate = ScrollbackQueries.fetchOutcome(in: context, viewIdentifier: "view", before: "anchor",
			                                               fetchLimit: 10, limitToDate: nil)
			guard case .failed(.ambiguousCursor) = duplicate else {
				Issue.record("An ambiguous cursor was classified as exhaustion")
				return
			}
		}
	}

	@Test("A date before 1970 is kept, and damaged rows neither fail a page nor end it", arguments: [
		ScrollbackAttribute.lineID, .lineData, .sessionID, .entryID, .createdAt,
	])
	func damagedRowsAreSkipped(missing column: ScrollbackAttribute) async throws {
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		try await context.perform {
			let coordinator = try NSPersistentStoreCoordinator(managedObjectModel: ScrollbackModelVersions.load().current)
			_ = try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
			context.persistentStoreCoordinator = coordinator
			func insert(_ name: String, date: TimeInterval, identifier: UInt) {
				ScrollbackQueries.insert(ScrollbackFixture.entry(name, date: date), in: context, entryIdentifier: identifier)
			}
			insert("before 1970", date: -10, identifier: 1)
			insert("old", date: 10, identifier: 2)
			for index in 0 ..< 5 {
				insert("damaged \(index)", date: 20, identifier: UInt(3 + index))
			}
			insert("new", date: 30, identifier: 8)
			for row in context.insertedObjects
				where (row.value(forKey: ScrollbackAttribute.lineID.rawValue) as? String)?.hasPrefix("damaged") == true
			{
				row.setValue(nil, forKey: column.rawValue)
			}

			let newest = ScrollbackQueries.fetchRowPage(
				in: context, viewIdentifier: "view", before: nil, fetchLimit: 2, limitToDate: nil
			).entries
			#expect(newest.map(\.uniqueIdentifier) == ["new", "old"])
			let oldest = ScrollbackQueries.fetchRowPage(
				in: context, viewIdentifier: "view", before: newest.last?.cursor, fetchLimit: 2, limitToDate: nil
			).entries
			#expect(oldest.map(\.uniqueIdentifier) == ["before 1970"])
			let forward = try ScrollbackQueries.fetchRows(
				in: context, viewIdentifier: "view", after: #require(oldest.first?.cursor), fetchLimit: 2
			).entries
			#expect(forward.map(\.uniqueIdentifier) == ["old", "new"])
			#expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: ScrollbackQueries.entityName)) == 8)
		}
	}
}
