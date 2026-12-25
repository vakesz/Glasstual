// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/** The whole-file work on a history store: copying its rows into another store,
 counting them and discarding a working copy.

 The schema upgrade and the move to another folder are both made of these, so
 a row is carried across the same way whichever of them runs. */
nonisolated enum ScrollbackRowCopy {
	/// How many rows are copied, and saved, together: the most a migration
	/// holds in memory at a time.
	static let batchSize = 500

	/** Copies every row of the old store into a new one, in batches.

	 Each row keeps all six original columns exactly; the searchable columns and
	 the message identifier are derived from its archive.
	 The batches bound memory: a batch is saved and forgotten before the next is read. */
	static func copyRows(
		from sourceURL: URL,
		sourceModel: NSManagedObjectModel,
		to destinationURL: URL,
		destinationModel: NSManagedObjectModel,
		options: [AnyHashable: Any],
		expectedCount: Int,
		progress: (@Sendable (Double) -> Void)?
	) throws {
		let sourceCoordinator = NSPersistentStoreCoordinator(managedObjectModel: sourceModel)
		let sourceStore = try sourceCoordinator.addPersistentStore(type: .sqlite, at: sourceURL, options: options)
		defer { try? sourceCoordinator.remove(sourceStore) }
		let destinationCoordinator = NSPersistentStoreCoordinator(managedObjectModel: destinationModel)
		let destinationStore = try destinationCoordinator.addPersistentStore(
			type: .sqlite, at: destinationURL, options: options
		)
		defer { try? destinationCoordinator.remove(destinationStore) }

		let source = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		source.persistentStoreCoordinator = sourceCoordinator
		let destination = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		destination.persistentStoreCoordinator = destinationCoordinator

		/* Identifiers only, so what is held for the whole copy is a few dozen
		 bytes a row; the rows themselves are read one batch at a time. */
		let identifiers = try source.performAndWait {
			let request = NSFetchRequest<NSManagedObjectID>(entityName: ScrollbackQueries.entityName)
			request.resultType = .managedObjectIDResultType
			return try source.fetch(request)
		}
		var copied = 0
		while copied < identifiers.count {
			let start = copied
			let end = min(copied + batchSize, identifiers.count)
			let batchIdentifiers = Array(identifiers[start ..< end])
			let batch = try source.performAndWait {
				let request = NSFetchRequest<NSManagedObject>(entityName: ScrollbackQueries.entityName)
				request.predicate = NSPredicate(format: "SELF IN %@", batchIdentifiers)
				request.returnsObjectsAsFaults = false
				let rows = try Dictionary(
					source.fetch(request).map { ($0.objectID, $0) }, uniquingKeysWith: { first, _ in first }
				)
				let batch = batchIdentifiers.compactMap { rows[$0] }.map(CopiedRow.init)
				source.reset()
				return batch
			}
			guard batch.count == batchIdentifiers.count else { throw CocoaError(.persistentStoreIncompleteSave) }
			try destination.performAndWait {
				guard let entity = NSEntityDescription.entity(
					forEntityName: ScrollbackQueries.entityName, in: destination
				) else { throw CocoaError(.persistentStoreInvalidType) }
				for row in batch {
					row.insert(into: NSManagedObject(entity: entity, insertInto: destination))
				}
				try destination.save()
				destination.reset()
			}
			copied = end
			progress?(expectedCount > 0 ? Double(copied) / Double(expectedCount) : 1)
		}
	}

	/// What one old row carries across: its original columns exactly, and the
	/// search columns and message identifier its archive yields.
	private struct CopiedRow: Sendable {
		let createdAt: Double?
		let entryID: Int64?
		let lineData: Data?
		let lineID: String?
		let sessionID: Int64?
		let viewID: String?
		let search: ScrollbackSearchFields
		let messageID: String?

		init(_ row: NSManagedObject) {
			createdAt = row.value(forKey: ScrollbackAttribute.createdAt.rawValue) as? Double
			entryID = row.value(forKey: ScrollbackAttribute.entryID.rawValue) as? Int64
			lineData = row.value(forKey: ScrollbackAttribute.lineData.rawValue) as? Data
			lineID = row.value(forKey: ScrollbackAttribute.lineID.rawValue) as? String
			sessionID = row.value(forKey: ScrollbackAttribute.sessionID.rawValue) as? Int64
			viewID = row.value(forKey: ScrollbackAttribute.viewID.rawValue) as? String
			// One decode serves every derived column.
			let line = lineData.flatMap { ChatLine(data: $0) }
			search = line.map(ScrollbackSearchFields.init(line:)) ?? .empty
			messageID = line?.messageIdentifier.flatMap { $0.isEmpty ? nil : $0 }
		}

		func insert(into object: NSManagedObject) {
			object.setValue(createdAt, forKey: ScrollbackAttribute.createdAt.rawValue)
			object.setValue(entryID, forKey: ScrollbackAttribute.entryID.rawValue)
			object.setValue(lineData, forKey: ScrollbackAttribute.lineData.rawValue)
			object.setValue(lineID, forKey: ScrollbackAttribute.lineID.rawValue)
			object.setValue(sessionID, forKey: ScrollbackAttribute.sessionID.rawValue)
			object.setValue(viewID, forKey: ScrollbackAttribute.viewID.rawValue)
			search.write(to: object)
			object.setValue(messageID, forKey: ScrollbackAttribute.messageID.rawValue)
		}
	}

	/// Removes a store. Core Data handles SQLite locks and the sidecars, and
	/// residual files are removed only after it confirms destruction: a failed
	/// destroy may mean another opener still has the store in use. A file that
	/// is no database has no opener, and is not handed to Core Data.
	@discardableResult
	static func discard(
		at url: URL, using coordinator: NSPersistentStoreCoordinator, options: [AnyHashable: Any]
	) -> Bool {
		let files = ScrollbackDatabaseFiles(url: url)
		if files.exists, files.isForeign == false {
			do {
				try coordinator.destroyPersistentStore(at: url, type: .sqlite, options: options)
			} catch {
				return false
			}
		}
		return files.remove()
	}

	static func rowCount(
		at url: URL, model: NSManagedObjectModel, options: [AnyHashable: Any]
	) throws -> Int {
		let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
		let store = try coordinator.addPersistentStore(type: .sqlite, at: url, options: options)
		defer { try? coordinator.remove(store) }
		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		context.persistentStoreCoordinator = coordinator
		return try context.performAndWait {
			try context.count(for: NSFetchRequest<NSManagedObject>(entityName: ScrollbackQueries.entityName))
		}
	}
}
