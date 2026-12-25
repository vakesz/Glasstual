// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
@testable import Glasstual
import Testing

/// One stored row as a test reads it back: the six original columns, the
/// three the searchable schema added and the message identifier the current
/// one added. `nil` marks a column the schema does not have, which is how the
/// old schemas' rows read.
nonisolated struct StoredRow: Hashable, Sendable {
	let entryID: Int64
	let createdAt: Double
	let data: Data
	let lineID: String
	let sessionID: Int64
	let viewID: String
	let plainText: String?
	let sender: String?
	let searchText: String?
	let messageID: String?

	init(
		entryID: Int64, createdAt: Double, data: Data, lineID: String, sessionID: Int64, viewID: String
	) {
		self.entryID = entryID
		self.createdAt = createdAt
		self.data = data
		self.lineID = lineID
		self.sessionID = sessionID
		self.viewID = viewID
		plainText = nil
		sender = nil
		searchText = nil
		messageID = nil
	}

	init(_ object: NSManagedObject) throws {
		entryID = try #require((object.value(forKey: ScrollbackAttribute.entryID.rawValue) as? NSNumber)?.int64Value)
		createdAt = try #require((object.value(forKey: ScrollbackAttribute.createdAt.rawValue) as? NSNumber)?.doubleValue)
		data = try #require(object.value(forKey: ScrollbackAttribute.lineData.rawValue) as? Data)
		lineID = try #require(object.value(forKey: ScrollbackAttribute.lineID.rawValue) as? String)
		sessionID = try #require((object.value(forKey: ScrollbackAttribute.sessionID.rawValue) as? NSNumber)?.int64Value)
		viewID = try #require(object.value(forKey: ScrollbackAttribute.viewID.rawValue) as? String)
		let hasSearchColumns = object.entity.propertiesByName[ScrollbackAttribute.plainText.rawValue] != nil
		plainText = hasSearchColumns ? object.value(forKey: ScrollbackAttribute.plainText.rawValue) as? String : nil
		sender = hasSearchColumns ? object.value(forKey: ScrollbackAttribute.sender.rawValue) as? String : nil
		searchText = hasSearchColumns ? object.value(forKey: ScrollbackAttribute.searchText.rawValue) as? String : nil
		let hasMessageColumn = object.entity.propertiesByName[ScrollbackAttribute.messageID.rawValue] != nil
		messageID = hasMessageColumn ? object.value(forKey: ScrollbackAttribute.messageID.rawValue) as? String : nil
	}

	/// The original columns only, which is what an upgrade has to leave alone.
	var original: StoredRow {
		StoredRow(entryID: entryID, createdAt: createdAt, data: data, lineID: lineID, sessionID: sessionID, viewID: viewID)
	}

	func insert(in context: NSManagedObjectContext, entity: NSEntityDescription) {
		let object = NSManagedObject(entity: entity, insertInto: context)
		object.setValue(NSNumber(value: entryID), forKey: ScrollbackAttribute.entryID.rawValue)
		object.setValue(NSNumber(value: createdAt), forKey: ScrollbackAttribute.createdAt.rawValue)
		object.setValue(data, forKey: ScrollbackAttribute.lineData.rawValue)
		object.setValue(lineID, forKey: ScrollbackAttribute.lineID.rawValue)
		object.setValue(NSNumber(value: sessionID), forKey: ScrollbackAttribute.sessionID.rawValue)
		object.setValue(viewID, forKey: ScrollbackAttribute.viewID.rawValue)
	}
}

/// The schemas a history store has had.
nonisolated enum ScrollbackSchema: CaseIterable, Sendable {
	case unindexed, indexed, searchable, current
}

/// History stores in any schema, minted and read back row by row.
@MainActor
enum ScrollbackSchemaFixture {
	static func archived(
		_ body: String,
		nickname: String? = "alice",
		type: ChatLineKind = .privateMessage,
		redacted: Bool = false,
		messageIdentifier: String? = nil
	) -> (data: Data, identifier: String) {
		var line = ChatLine()
		line.messageBody = body
		line.nickname = nickname
		line.lineType = type
		line.messageIdentifier = messageIdentifier
		if redacted {
			line.redact()
		}
		let entry = line.scrollbackEntry(forView: "unused")
		return (entry.data, line.uniqueIdentifier)
	}

	/// Mints a store in an earlier schema. Only the six original columns are
	/// written, which is all a copy reads from it.
	static func seedStore(at url: URL, schema: ScrollbackSchema, rows: [StoredRow]) async throws {
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		try await context.perform {
			let model = try model(for: schema)
			let entity = try #require(model.entitiesByName[ScrollbackQueries.entityName])
			let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
			let store = try coordinator.addPersistentStore(type: .sqlite, at: url)
			context.persistentStoreCoordinator = coordinator
			for row in rows {
				row.insert(in: context, entity: entity)
			}
			try context.save()
			context.reset()
			try coordinator.remove(store)
		}
	}

	nonisolated static func model(for schema: ScrollbackSchema) throws -> NSManagedObjectModel { // nonisolated: pure
		let versions = try ScrollbackModelVersions.load()
		return switch schema {
		case .unindexed: versions.unindexed
		case .indexed: versions.indexed
		case .searchable: versions.searchable
		case .current: versions.current
		}
	}

	static func readRows(at url: URL, schema: ScrollbackSchema) async throws -> [StoredRow] {
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		return try await context.perform {
			let model = try model(for: schema)
			let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
			let store = try coordinator.addPersistentStore(type: .sqlite, at: url)
			context.persistentStoreCoordinator = coordinator
			defer { try? coordinator.remove(store) }
			let request = NSFetchRequest<NSManagedObject>(entityName: ScrollbackQueries.entityName)
			return try context.fetch(request).map(StoredRow.init)
		}
	}

	static func sampleRows() -> [StoredRow] {
		let plain = archived("Hello World")
		let accented = archived("Caf\u{00E9} \u{02}bold\u{02} \u{03}04red\u{03} done", nickname: "bob")
		let action = archived("waves hello", nickname: "carol", type: .action)
		let join = archived("joined the channel", nickname: "dave", type: .join)
		let deleted = archived("a secret that was deleted", nickname: "erin", redacted: true)
		return [
			StoredRow(entryID: 1, createdAt: 1000, data: plain.data, lineID: plain.identifier, sessionID: 5, viewID: "main"),
			StoredRow(entryID: 2, createdAt: 1001, data: accented.data, lineID: accented.identifier, sessionID: 5, viewID: "main"),
			StoredRow(entryID: 3, createdAt: 1002, data: action.data, lineID: action.identifier, sessionID: 5, viewID: "main"),
			StoredRow(entryID: 4, createdAt: 1003, data: join.data, lineID: join.identifier, sessionID: 5, viewID: "main"),
			StoredRow(entryID: 5, createdAt: 1004, data: deleted.data, lineID: deleted.identifier, sessionID: 5, viewID: "main"),
			StoredRow(entryID: 1, createdAt: 1005, data: Data("not a property list".utf8), lineID: "broken", sessionID: 6, viewID: "side"),
			// Two physical rows that share a line identity must both survive.
			StoredRow(entryID: 2, createdAt: 1006, data: plain.data, lineID: "shared", sessionID: 6, viewID: "side"),
			StoredRow(entryID: 2, createdAt: 1006, data: plain.data, lineID: "shared", sessionID: 6, viewID: "side"),
		]
	}
}
