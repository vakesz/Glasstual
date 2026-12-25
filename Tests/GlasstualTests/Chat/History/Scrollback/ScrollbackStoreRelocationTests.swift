// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation
@testable import Glasstual
import Synchronization
import Testing

/// The one-time move of the history database to another folder: what it opens
/// from every state a move can leave behind, and that no failure loses a line.
@MainActor
@Suite("Scrollback store relocation")
struct ScrollbackStoreRelocationTests {
	private static let filename = "history.sqlite"

	/// A folder of caches and one of support files, both scratch.
	private struct Folders {
		let root: URL
		let old: URL
		let new: URL
		let working: URL

		init() throws {
			root = try ScrollbackFixture.makeDirectory(prefix: "scrollback-move-")
			let caches = root.appendingPathComponent("Caches", isDirectory: true)
			let support = root.appendingPathComponent("Support", isDirectory: true)
			for folder in [caches, support] {
				try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			}
			old = caches.appendingPathComponent(filename)
			new = support.appendingPathComponent(filename)
			working = ScrollbackStoreRelocation.workingURL(for: new)
		}

		func remove() {
			try? FileManager.default.removeItem(at: root)
		}

		func relocation(
			willPerform: @escaping @Sendable (ScrollbackStoreRelocation.Step) throws -> Void = { _ in }
		) -> ScrollbackStoreRelocation {
			ScrollbackStoreRelocation(
				filename: filename, from: old.deletingLastPathComponent().path, to: new.deletingLastPathComponent().path,
				willPerform: willPerform
			)
		}

		/// Which of the three databases are there.
		var present: Set<String> {
			var names: Set<String> = []
			for (name, url) in [("old", old), ("new", new), ("working", working)]
				where ScrollbackDatabaseFiles(url: url).hasRemnants
			{
				names.insert(name)
			}
			return names
		}
	}

	private func row(_ index: Int64) -> StoredRow {
		let line = ScrollbackSchemaFixture.archived("line \(index)")
		return StoredRow(
			entryID: index, createdAt: Double(1000 + index), data: line.data, lineID: line.identifier, sessionID: 1, viewID: "main"
		)
	}

	private func rows(at url: URL, schema: ScrollbackSchema = .current) async throws -> Set<StoredRow> {
		try await Set(ScrollbackSchemaFixture.readRows(at: url, schema: schema).map(\.original))
	}

	private func mark(_ url: URL, identifier: String, rowCount: Int) throws {
		var metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
		metadata[ScrollbackStoreRelocation.sourceIdentifierKey] = identifier
		metadata[ScrollbackStoreRelocation.sourceRowCountKey] = rowCount
		try NSPersistentStoreCoordinator.setMetadata(metadata, type: .sqlite, at: url)
	}

	private func identifier(of url: URL) throws -> String {
		let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
		return try #require(metadata[NSStoreUUIDKey] as? String)
	}

	// MARK: - Moving

	@Test("A store of any schema moves with every row as it was", arguments: ScrollbackSchema.allCases)
	func everySchemaMoves(_ schema: ScrollbackSchema) async throws {
		let folders = try Folders()
		defer { folders.remove() }
		let seeded = ScrollbackSchemaFixture.sampleRows()
		try await ScrollbackSchemaFixture.seedStore(at: folders.old, schema: schema, rows: seeded)
		let fractions = Mutex<[Double]>([])
		let store = ScrollbackStore(
			filenameSetting: ScrollbackFilenameFixture(Self.filename).store,
			migrationProgress: { fraction in fractions.withLock { $0.append(fraction) } }
		)
		let location = ScrollbackLocation(
			directory: folders.new.deletingLastPathComponent().path,
			previousDirectory: folders.old.deletingLastPathComponent().path
		)

		#expect(await store.openDatabase(at: location).isOpen)
		// Opening again while it is open is the same database.
		#expect(await store.openDatabase(at: location).isOpen)
		#expect(await store.close() == .saved)

		#expect(folders.present == ["new"])
		let moved = try await ScrollbackSchemaFixture.readRows(at: folders.new, schema: .current)
		#expect(moved.count == seeded.count)
		#expect(Set(moved.map(\.original)) == Set(seeded))
		#expect(moved.contains { $0.plainText == "Hello World" })
		let reported = fractions.withLock { $0 }
		#expect(reported.first == 0)
		#expect(reported.last == 1)
		#expect(reported == reported.sorted())
	}

	// MARK: - What an interrupted move leaves

	enum LeftBehind: CaseIterable {
		case nothing, old, oldAndWorking, oldNewAndWorking
		case finished, finishedFromAnother, finishedAndOldWrittenSince
		case workingOnly, voidNewInUse, damagedOldAndWorking

		var opensOld: Bool {
			self == .damagedOldAndWorking
		}

		/// The databases there once the move has run.
		var expected: Set<String> {
			switch self {
			case .nothing: []
			case .old, .oldAndWorking, .oldNewAndWorking, .finished: ["new"]
			case .finishedFromAnother, .finishedAndOldWrittenSince: ["old", "new"]
			case .workingOnly: ["working"]
			case .voidNewInUse: ["old", "new", "working"]
			case .damagedOldAndWorking: ["old", "working"]
			}
		}
	}

	@Test("Every state a move can leave is resolved without losing the complete copy", arguments: LeftBehind.allCases)
	func resolvesEveryState(_ state: LeftBehind) async throws {
		let folders = try Folders()
		defer { folders.remove() }
		let complete = (1 ... 4).map(row)
		func seed(_ url: URL, _ rows: [StoredRow]) async throws {
			try await ScrollbackSchemaFixture.seedStore(at: url, schema: .current, rows: rows)
		}
		var expectedRows = Set(complete)
		switch state {
		case .nothing:
			expectedRows = []
		case .old:
			try await seed(folders.old, complete)
		case .oldAndWorking:
			try await seed(folders.old, complete)
			try Data("half a copy".utf8).write(to: folders.working)
		case .oldNewAndWorking:
			try await seed(folders.old, complete)
			try await seed(folders.new, Array(complete.prefix(2)))
			try await seed(folders.working, complete)
		case .finished:
			try await seed(folders.old, complete)
			try await seed(folders.new, complete)
			try mark(folders.new, identifier: identifier(of: folders.old), rowCount: 4)
		case .finishedFromAnother:
			try await seed(folders.old, [row(9)])
			try await seed(folders.new, complete)
			try mark(folders.new, identifier: UUID().uuidString, rowCount: 1)
		case .finishedAndOldWrittenSince:
			try await seed(folders.old, complete + [row(9)])
			try await seed(folders.new, complete)
			try mark(folders.new, identifier: identifier(of: folders.old), rowCount: 4)
		case .workingOnly:
			try await seed(folders.working, complete)
			expectedRows = []
		case .voidNewInUse:
			try await seed(folders.old, [row(9)])
			try await seed(folders.new, complete)
			try await seed(folders.working, complete)
		case .damagedOldAndWorking:
			try Data("no database".utf8).write(to: folders.old)
			try await seed(folders.working, complete)
			expectedRows = []
		}

		let url = folders.relocation().databaseURL()

		#expect(url == (state.opensOld ? folders.old : folders.new))
		#expect(folders.present == state.expected)
		if expectedRows.isEmpty == false {
			#expect(try await rows(at: url) == expectedRows)
		}
		if state == .workingOnly || state == .damagedOldAndWorking {
			#expect(try await rows(at: folders.working) == Set(complete))
		}
	}

	// MARK: - Failure

	@Test(
		"A move that fails at any step opens the old store, and lines written there move at the next launch",
		arguments: ScrollbackStoreRelocation.Step.allCases.filter { $0 != .deleteOld && $0 != .discardNew }
	)
	func failureKeepsTheOldStore(at step: ScrollbackStoreRelocation.Step) async throws {
		let folders = try Folders()
		defer { folders.remove() }
		let seeded = (1 ... 4).map(row)
		try await ScrollbackSchemaFixture.seedStore(at: folders.old, schema: .indexed, rows: seeded)

		let url = folders.relocation {
			if $0 == step {
				throw CocoaError(.fileWriteOutOfSpace)
			}
		}.databaseURL()

		#expect(url == folders.old)
		#expect(try await rows(at: folders.old, schema: .indexed) == Set(seeded))

		// The session that follows upgrades the old store in place and writes to it.
		let store = ScrollbackStore(filenameSetting: ScrollbackFilenameFixture(Self.filename).store)
		#expect(await store.openDatabase(inDirectory: folders.old.deletingLastPathComponent().path).isOpen)
		#expect(await store.writeChatLine(ScrollbackFixture.entry("written meanwhile", view: "main")) == .accepted)
		#expect(await store.close() == .saved)

		#expect(folders.relocation().databaseURL() == folders.new)
		#expect(folders.present == ["new"])
		let moved = try await rows(at: folders.new)
		#expect(moved.count == 5)
		#expect(moved.isSuperset(of: seeded))
		#expect(moved.contains { $0.lineID == "written meanwhile" })
	}

	@Test("A new store that cannot be cleared keeps the working copy, which marks it as void")
	func voidStoreStaysMarked() async throws {
		let folders = try Folders()
		defer { folders.remove() }
		let seeded = (1 ... 4).map(row)
		try await ScrollbackSchemaFixture.seedStore(at: folders.old, schema: .current, rows: seeded)
		let clears = Mutex(0)

		let url = folders.relocation { step in
			if step == .verifyMoved {
				throw CocoaError(.fileWriteOutOfSpace)
			}
			// The first clearing is the one before the copy.
			if step == .discardNew, clears.withLock({ $0 += 1; return $0 }) > 1 {
				throw CocoaError(.fileWriteNoPermission)
			}
		}.databaseURL()

		#expect(url == folders.old)
		#expect(folders.present == ["old", "new", "working"])
		#expect(folders.relocation().databaseURL() == folders.new)
		#expect(folders.present == ["new"])
		#expect(try await rows(at: folders.new) == Set(seeded))
	}

	@Test("An old store that cannot be deleted is tried again at the next launch")
	func deletionIsRetried() async throws {
		let folders = try Folders()
		defer { folders.remove() }
		let seeded = (1 ... 4).map(row)
		try await ScrollbackSchemaFixture.seedStore(at: folders.old, schema: .current, rows: seeded)

		let url = folders.relocation {
			if $0 == .deleteOld {
				throw CocoaError(.fileWriteNoPermission)
			}
		}.databaseURL()
		#expect(url == folders.new)
		#expect(folders.present == ["old", "new"])
		#expect(try await rows(at: folders.old) == Set(seeded))

		// Lines written to the new store do not make the old one look different.
		let store = ScrollbackStore(filenameSetting: ScrollbackFilenameFixture(Self.filename).store)
		#expect(await store.openDatabase(inDirectory: folders.new.deletingLastPathComponent().path).isOpen)
		#expect(await store.writeChatLine(ScrollbackFixture.entry("after the move", view: "main")) == .accepted)
		#expect(await store.close() == .saved)

		#expect(folders.relocation().databaseURL() == folders.new)
		#expect(folders.present == ["new"])
		#expect(try await rows(at: folders.new).count == 5)
	}

	@Test("A store no build of this application wrote is not moved")
	func unknownStoreStays() throws {
		let folders = try Folders()
		defer { folders.remove() }
		let contents = Data("not a database".utf8)
		try contents.write(to: folders.old)

		#expect(folders.relocation().databaseURL() == folders.old)
		#expect(folders.present == ["old"])
		#expect(try Data(contentsOf: folders.old) == contents)
	}
}
