// Copyright (c) 2016 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CoreData
import Foundation
import os

/// The Core Data requests and readers the scrollback store runs.
///
/// Every function here runs inside a `perform` block on the context it is
/// handed, so none of them may touch `ScrollbackStore` state: the actor
/// passes in the values a query needs and gets a `Sendable` result back.
/// `NSManagedObjectContext` is itself `Sendable`; fetch requests and the
/// model are not, so both are built from the context inside the block.
nonisolated enum ScrollbackQueries {
	static let modelName = "ScrollbackStorageModel"
	static let entityName = "ScrollbackEntry"

	static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "ScrollbackQueries"
	)

	/// Which rows a deletion covers. `Sendable` so it can cross to the
	/// context's queue, where the request is built from it.
	enum Deletion: Sendable {
		/// Every row of the view whose entry identifier is at most the ceiling:
		/// the rows written before the removal was asked for. A line written
		/// while it runs is newer, and stays.
		case everything(throughEntryIdentifier: UInt)
		case retainingNewest(count: UInt)
	}

	/// Rows a deletion removed, together with the unique identifiers the store's
	/// owner has to be told about. Returned rather than reported from here:
	/// telling anyone belongs to the actor, not to the context's queue.
	struct DeletionResult: Sendable {
		let deletedCount: UInt
		let uniqueIdentifiers: [String]
		/// Whether rows the deletion covers were left for another chunk.
		var hasMore = false
	}

	// MARK: - Stack

	/// How every history store is opened. The explicit upgrade handles only the
	/// known earlier schemas: a migration is never inferred for any other store.
	static var storeOptions: [AnyHashable: Any] {
		[
			NSMigratePersistentStoresAutomaticallyOption: false,
			NSInferMappingModelAutomaticallyOption: false,
			NSSQLitePragmasOption: ["synchronous": "NORMAL", "journal_mode": "WAL"],
		]
	}

	/// Builds the stack, or throws what stopped it. The reason travels: it is
	/// the only thing the failure alert has to tell the reader.
	///
	/// - Parameter migrationProgress: Told how far an upgrade of an existing
	///   store has got, from 0 to 1. Not called for a store that needs none.
	static func makeStack(
		at url: URL,
		migrationProgress: (@Sendable (Double) -> Void)? = nil
	) throws -> NSManagedObjectContext {
		let versions: ScrollbackModelVersions
		do {
			versions = try ScrollbackModelVersions.load()
		} catch {
			logger.error("Scrollback model is missing")
			throw error
		}

		let coordinator = NSPersistentStoreCoordinator(managedObjectModel: versions.current)
		let options = storeOptions

		do {
			try ScrollbackModelMigration.upgradeIfNeeded(
				at: url, versions: versions, using: coordinator, options: options, progress: migrationProgress
			)
			_ = try coordinator.addPersistentStore(type: .sqlite, at: url, options: options)
		} catch {
			logger.error("Error opening persistent store: \(error.localizedDescription, privacy: .public)")

			throw error
		}

		let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
		context.persistentStoreCoordinator = coordinator
		context.undoManager = nil

		return context
	}

	/// Lets go of the database files. Without it SQLite keeps them open for as
	/// long as anything holds the context, and complains when they are removed.
	static func detachStores(of context: NSManagedObjectContext) {
		context.reset()
		guard let coordinator = context.persistentStoreCoordinator else { return }
		for store in coordinator.persistentStores {
			do {
				try coordinator.remove(store)
			} catch {
				logger.error("Failed to close the persistent store: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	// MARK: - Reads

	/// Allocation must include every row, even one excluded by the display date
	/// filter or carrying an unreadable archive. A failed read must not restart IDs.
	static func initialCounts(
		in context: NSManagedObjectContext,
		viewIdentifier: String
	) throws -> (lineCount: UInt, maximumIdentifier: UInt) {
		let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
		request.predicate = NSPredicate(
			format: "%K == %@", ScrollbackAttribute.viewID.rawValue, viewIdentifier
		)
		request.includesPendingChanges = true
		let lineCount = try UInt(context.count(for: request))
		request.sortDescriptors = [
			NSSortDescriptor(key: ScrollbackAttribute.entryID.rawValue, ascending: false),
		]
		request.fetchLimit = 1
		let maximum = try (context.fetch(request).first?.value(
			forKey: ScrollbackAttribute.entryID.rawValue
		) as? NSNumber)?.int64Value ?? 0

		return (lineCount, UInt(max(0, maximum)))
	}
}
