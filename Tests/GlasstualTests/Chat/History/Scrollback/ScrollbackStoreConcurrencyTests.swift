import CoreData
import Foundation
@testable import Glasstual
import Testing

/** Writes a line the first time a chunked removal reports, and holds the
 removal until that write is queued behind it, so the removal's next chunk
 can only run after the write had its turn. */
private actor InterleavingWriter {
	private var store: ScrollbackStore?
	private(set) var reports: [[String]] = []

	func attach(_ store: ScrollbackStore) {
		self.store = store
	}

	func chunkDeleted(_ identifiers: [String]) async {
		reports.append(identifiers)
		guard reports.count == 1, let store else { return }
		let late = ScrollbackEntry(
			lineData: Data("late".utf8), uniqueIdentifier: "late", viewIdentifier: "view",
			sessionIdentifier: 1, creationDate: 50
		)
		Task { await store.writeChatLine(late) }
		while await store.pendingOperationCount < 1 {
			await Task.yield()
		}
	}
}

@Suite("Scrollback store")
struct ScrollbackStoreConcurrencyTests {
	@Test("Reopening allocates above the greatest insertion ID, not the newest timestamp")
	func reopeningAppendsAboveMaximumIdentifier() async throws {
		let harness = try ScrollbackStoreHarness()
		#expect(await harness.openDatabase())
		let newest = ScrollbackStoreHarness.entry("newest", date: 300)
		let oldest = ScrollbackStoreHarness.entry("oldest", date: 100)
		await harness.write(newest)
		await harness.write(oldest)
		await harness.close()

		#expect(await harness.openDatabase())
		let appended = ScrollbackStoreHarness.entry("middle", date: 200)
		await harness.write(appended)
		await harness.close()

		let rows = try await harness.persistedRows(inView: "history")
		#expect(rows.map(\.identifier) == [1, 2, 3])
		#expect(rows.map(\.entry.uniqueIdentifier) == [newest, oldest, appended].map(\.uniqueIdentifier))
		#expect(rows.map(\.entry.data) == [newest, oldest, appended].map(\.data))
		#expect(rows.map(\.entry.creationDate) == [300, 100, 200])
		await harness.shutdown()
	}

	@Test("Concurrent first writes share initialized counts on empty and persisted views")
	func concurrentFirstWritesAllocateUniqueIdentifiers() async throws {
		let harness = try ScrollbackStoreHarness()
		let seed = ScrollbackStoreHarness.entry("seed", date: 300, view: "persisted")
		try await harness.seed([(50, seed)])
		#expect(await harness.openDatabase())
		let entries = ["empty", "persisted"].flatMap { view in
			(0 ..< 40).map { ScrollbackStoreHarness.entry("\(view)-\($0)", date: 200, view: view) }
		}
		await withDiscardingTaskGroup { group in
			for entry in entries {
				group.addTask { await harness.write(entry) }
			}
		}
		await harness.close()

		let empty = try await harness.persistedRows(inView: "empty")
		let persisted = try await harness.persistedRows(inView: "persisted")
		#expect(empty.map(\.identifier) == Array(UInt(1) ... 40))
		#expect(persisted.map(\.identifier) == Array(UInt(50) ... 90))
		#expect(Set(empty.map(\.entry.uniqueIdentifier) + persisted.map(\.entry.uniqueIdentifier))
			== Set(entries.map(\.uniqueIdentifier) + [seed.uniqueIdentifier]))
		await harness.shutdown()
	}

	@Test("Maximum allocation includes rows beyond the display cutoff and stops at Int64 max")
	func allocationIncludesHiddenRowsAndRejectsExhaustion() async throws {
		let harness = try ScrollbackStoreHarness()
		let future = ScrollbackStoreHarness.entry("future", date: Date.distantFuture.timeIntervalSince1970 + 1)
		let exhausted = ScrollbackStoreHarness.entry("exhausted", date: 100, view: "exhausted")
		try await harness.seed([(90, future), (UInt(Int64.max), exhausted)])
		#expect(await harness.openDatabase())
		await harness.write(ScrollbackStoreHarness.entry("append", date: 100))
		await harness.write(ScrollbackStoreHarness.entry("cannot allocate", date: 200, view: "exhausted"))
		await harness.close()
		#expect(try await harness.persistedRows(inView: "history").map(\.identifier) == [90, 91])
		let rows = try await harness.persistedRows(inView: "exhausted")
		#expect(rows.map(\.identifier) == [UInt(Int64.max)])
		#expect(rows.map(\.entry.data) == [exhausted.data])
		await harness.shutdown()
	}

	@Test(
		"Incompatible SQLite stores are preserved even when a destructive mapping is inferable",
		arguments: [false, true]
	)
	func failedOpenPreservesTheSelectedDatabase(inferable: Bool) async throws {
		let harness = try ScrollbackStoreHarness()
		let filenameSetting = ScrollbackFilenameFixture.unique()
		let directory = harness.directory
		let url = directory.appendingPathComponent(filenameSetting.filename)
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		let payload = Data("irreplaceable scrollback archive".utf8)
		let entityName = inferable ? "UnrecognizedHistoryVersion" : ScrollbackQueries.entityName
		let original = try await context.perform {
			let attribute = NSAttributeDescription()
			attribute.name = ScrollbackAttribute.entryID.rawValue
			attribute.attributeType = .binaryDataAttributeType
			let entity = NSEntityDescription()
			entity.name = entityName
			entity.managedObjectClassName = "NSManagedObject"
			entity.properties = [attribute]
			let model = NSManagedObjectModel()
			model.entities = [entity]
			let modelURL = try #require(Bundle(for: Connection.self).url(
				forResource: ScrollbackQueries.modelName, withExtension: "momd"
			))
			let destination = try #require(NSManagedObjectModel(contentsOf: modelURL))
			if inferable {
				// Removing an unrelated entity is a valid, but data-losing, lightweight migration.
				_ = try NSMappingModel.inferredMappingModel(forSourceModel: model, destinationModel: destination)
			} else {
				// The same entity's binary identifier cannot migrate to the app's integer identifier.
				#expect(throws: (any Error).self) {
					_ = try NSMappingModel.inferredMappingModel(forSourceModel: model, destinationModel: destination)
				}
			}
			let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
			let persistentStore = try coordinator.addPersistentStore(type: .sqlite, at: url)
			context.persistentStoreCoordinator = coordinator
			let object = NSManagedObject(entity: entity, insertInto: context)
			object.setValue(payload, forKey: ScrollbackAttribute.entryID.rawValue)
			try context.save()
			let metadata = coordinator.metadata(for: persistentStore)
			let hashes = try #require(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
			let identifier = try #require(metadata[NSStoreUUIDKey] as? String)
			context.reset()
			try coordinator.remove(persistentStore)
			return (hashes: hashes, identifier: identifier)
		}

		let store = ScrollbackStore(filenameSetting: filenameSetting.store)
		for _ in 0 ..< 2 {
			let outcome = await store.openDatabase(inDirectory: directory.path)
			#expect(outcome.isOpen == false)
			if case let .failed(reason, _) = outcome {
				#expect(reason != nil)
			}
		}
		await store.close()
		let archives = try await context.perform {
			let coordinator = try #require(context.persistentStoreCoordinator)
			let persistentStore = try coordinator.addPersistentStore(type: .sqlite, at: url)
			defer { try? coordinator.remove(persistentStore) }
			let metadata = coordinator.metadata(for: persistentStore)
			#expect(metadata[NSStoreModelVersionHashesKey] as? [String: Data] == original.hashes)
			#expect(metadata[NSStoreUUIDKey] as? String == original.identifier)
			let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
			let archives = try context.fetch(request).compactMap {
				$0.value(forKey: ScrollbackAttribute.entryID.rawValue) as? Data
			}
			context.reset()
			return archives
		}
		#expect(archives == [payload])
		let databases = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "sqlite" }
		#expect(databases.map(\.lastPathComponent) == [filenameSetting.filename])
		await harness.shutdown()
	}

	@Test("Ten concurrent fetches all see the lines that were written")
	func concurrentFetchesAllSeeTheWrites() async throws {
		let harness = try ScrollbackStoreHarness()
		#expect(await harness.openDatabase())

		let view = "view-\(UUID().uuidString)"
		let lineCount = 40
		for index in 0 ..< lineCount {
			await harness.write(index, inView: view)
		}
		await harness.save()

		let results = await withTaskGroup(of: Int.self) { group in
			for _ in 0 ..< 10 {
				group.addTask { await harness.lineCount(inView: view, limit: UInt(lineCount)) }
			}
			var values: [Int] = []
			for await value in group {
				values.append(value)
			}
			return values
		}

		#expect(results.count == 10)
		#expect(Set(results) == [lineCount])
		await harness.shutdown()
	}

	@Test("Forgetting a view reports its lines and empties it")
	func forgettingAViewReportsAndEmptiesIt() async throws {
		let harness = try ScrollbackStoreHarness()
		#expect(await harness.openDatabase())

		let view = "view-\(UUID().uuidString)"
		for index in 0 ..< 5 {
			await harness.write(index, inView: view)
		}
		await harness.save()
		#expect(await harness.lineCount(inView: view) == 5)

		await harness.forgetView(view)

		#expect(await harness.lineCount(inView: view) == 0)
		#expect(await Set(harness.deletedIdentifiers) == Set((0 ..< 5).map { "line-\($0)" }))
		await harness.shutdown()
	}

	@Test("Two views written at once do not see each other's lines")
	func viewsAreIsolatedFromEachOther() async throws {
		let harness = try ScrollbackStoreHarness()
		#expect(await harness.openDatabase())

		let first = "view-\(UUID().uuidString)"
		let second = "view-\(UUID().uuidString)"
		for index in 0 ..< 12 {
			await harness.write(index, inView: index.isMultiple(of: 2) ? first : second)
		}
		await harness.save()

		async let firstCount = harness.lineCount(inView: first)
		async let secondCount = harness.lineCount(inView: second)
		#expect(await firstCount == 6)
		#expect(await secondCount == 6)
		await harness.shutdown()
	}

	@Test("A chunked removal lets a queued write in between chunks, and the write stays", .timeLimit(.minutes(1)))
	func chunkedForgetInterleavesQueuedWrite() async throws {
		let directory = URL(fileURLWithPath: NSTemporaryDirectory())
			.appendingPathComponent("scrollback-chunks-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let writer = InterleavingWriter()
		let store = ScrollbackStore(
			filenameSetting: ScrollbackFilenameFixture.unique().store,
			deletionChunkSize: 10,
			deletionHandler: { identifiers, _ in await writer.chunkDeleted(identifiers) }
		)
		await writer.attach(store)
		await store.setMaximumLineCount(10000)
		#expect(await store.openDatabase(inDirectory: directory.path).isOpen)
		for index in 0 ..< 25 {
			await store.writeChatLine(ScrollbackEntry(
				lineData: Data("line \(index)".utf8), uniqueIdentifier: "line-\(index)", viewIdentifier: "view",
				sessionIdentifier: 1, creationDate: TimeInterval(100 + index)
			))
		}

		guard case let .deleted(result) = await store.forgetView("view") else {
			Issue.record("The removal did not delete")
			return
		}

		// The late line is older by its own time, but was written after the
		// removal was asked for, so it is not one of the rows the removal covers.
		#expect(result.deletedCount == 25)
		let reports = await writer.reports
		#expect(reports.count >= 3)
		#expect(Set(reports.joined()) == Set((0 ..< 25).map { "line-\($0)" }))
		#expect(await store.fetchOutcome(.newestEntries(forView: "view", fetchLimit: 100)).entries
			.map(\.uniqueIdentifier) == ["late"])
		#expect(await store.close() == .saved)
	}
}
