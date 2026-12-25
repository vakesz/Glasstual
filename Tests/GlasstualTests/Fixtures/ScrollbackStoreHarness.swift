import CoreData
import Foundation
@testable import Glasstual
import Testing

private actor DeletionRecorder {
	private(set) var identifiers: [String] = []

	func record(_ newIdentifiers: [String]) {
		identifiers.append(contentsOf: newIdentifiers)
	}
}

/// Drives the real in-process store while keeping temporary-file cleanup and
/// observation behind one actor.
actor ScrollbackStoreHarness {
	private let store: ScrollbackStore
	private let recorder: DeletionRecorder
	private let filenameSetting: ScrollbackFilenameFixture

	let directory: URL

	init() throws {
		directory = URL(fileURLWithPath: NSTemporaryDirectory())
			.appendingPathComponent("scrollback-log-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

		let recorder = DeletionRecorder()
		self.recorder = recorder
		let filenameSetting = ScrollbackFilenameFixture.unique()
		self.filenameSetting = filenameSetting
		store = ScrollbackStore(filenameSetting: filenameSetting.store, deletionHandler: { identifiers, _ in
			await recorder.record(identifiers)
		})
	}

	func shutdown() async {
		await store.close()
		try? FileManager.default.removeItem(at: directory)
	}

	var deletedIdentifiers: [String] {
		get async { await recorder.identifiers }
	}

	func openDatabase() async -> Bool {
		await store.setMaximumLineCount(10000)
		return await store.openDatabase(inDirectory: directory.path).isOpen
	}

	func close() async {
		await store.close()
	}

	func seed(_ rows: [(identifier: UInt, entry: ScrollbackEntry)]) async throws {
		try await ScrollbackFixture.withContext(at: directory.appendingPathComponent(filenameSetting.filename)) { context in
			for row in rows {
				ScrollbackQueries.insert(row.entry, in: context, entryIdentifier: row.identifier)
			}
			try context.save()
		}
	}

	func persistedRows(inView view: String) async throws -> [(identifier: UInt, entry: ScrollbackEntry)] {
		try await ScrollbackFixture.withContext(at: directory.appendingPathComponent(filenameSetting.filename)) { context in
			let request = NSFetchRequest<NSManagedObject>(entityName: ScrollbackQueries.entityName)
			request.predicate = NSPredicate(
				format: "%K == %@", ScrollbackAttribute.viewID.rawValue, view
			)
			request.sortDescriptors = [
				NSSortDescriptor(key: ScrollbackAttribute.entryID.rawValue, ascending: true),
				NSSortDescriptor(key: ScrollbackAttribute.lineID.rawValue, ascending: true),
			]
			return try context.fetch(request).map { object in
				let identifier = try #require(object
					.value(forKey: ScrollbackAttribute.entryID.rawValue) as? NSNumber)
				let entry = try #require(ScrollbackEntry(managedObject: object))
				return (identifier.uintValue, entry)
			}
		}
	}

	func write(_ entry: ScrollbackEntry) async {
		await store.writeChatLine(entry)
	}

	/// A page named by the line it ends before, oldest first, or — with no
	/// anchor — the newest rows the view holds, newest first.
	func fetch(
		inView view: String,
		before: String? = nil,
		limit: UInt = 100,
		limitToDate: Date? = nil
	) async -> [ScrollbackEntry] {
		if let before {
			return await store.fetchOutcome(ScrollbackFetchRequest(
				viewIdentifier: view,
				kind: .before(uniqueIdentifier: before, fetchLimit: limit, limitToDate: limitToDate)
			)).entries
		}
		return await store.fetchOutcome(ScrollbackFetchRequest(
			viewIdentifier: view,
			kind: .rowPage(before: nil, fetchLimit: limit, limitToDate: limitToDate)
		)).entries
	}

	func fetchOutcome(_ request: ScrollbackFetchRequest) async -> ScrollbackFetchOutcome {
		await store.fetchOutcome(request)
	}

	func write(_ index: Int, inView view: String) async {
		await store.writeChatLine(ScrollbackEntry(
			lineData: Data("line \(index)".utf8),
			uniqueIdentifier: "line-\(index)",
			viewIdentifier: view,
			sessionIdentifier: 1,
			creationDate: Date().timeIntervalSince1970
		))
	}

	func save() async {
		await store.saveData()
	}

	func forgetView(_ view: String) async {
		await store.forgetView(view)
	}

	func lineCount(inView view: String, limit: UInt = 100) async -> Int {
		await store.fetchOutcome(.newestEntries(forView: view, fetchLimit: limit)).entries.count
	}

	/// A stored message saying `label`.
	static func entry(_ label: String, date: TimeInterval, view: String = "history") -> ScrollbackEntry {
		var line = ChatLine()
		line.receivedAt = Date(timeIntervalSince1970: date)
		line.messageBody = label
		return line.scrollbackEntry(forView: view)
	}
}
