// Copyright (c) 2016 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation
import os

nonisolated extension ScrollbackQueries {
	static func fetchOutcome(
		in context: NSManagedObjectContext,
		viewIdentifier: String,
		before uniqueIdentifier: String,
		fetchLimit: UInt,
		limitToDate: Date?
	) -> ScrollbackFetchOutcome {
		guard fetchLimit > 0 else { return .failed(.invalidRequest) }
		if let limitToDate, !limitToDate.timeIntervalSince1970.isFinite {
			return .failed(.invalidRequest)
		}
		let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
		request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
			NSPredicate(format: "%K == %@", ScrollbackAttribute.viewID.rawValue, viewIdentifier),
			NSPredicate(format: "%K == %@", ScrollbackAttribute.lineID.rawValue, uniqueIdentifier),
		])

		// The public cursor names a line, not a Core Data row. Do not guess if
		// the store contains multiple rows with that same line identity.
		request.fetchLimit = 2
		request.includesPendingChanges = true
		request.includesPropertyValues = true
		request.returnsObjectsAsFaults = false

		do {
			try context.obtainPermanentIDs(for: Array(context.insertedObjects))
			let anchors = try context.fetch(request)
			if anchors.count > 1 {
				logger.error("Cannot paginate history from a duplicate line identifier")
				return .failed(.ambiguousCursor)
			}
			guard let anchor = anchors.first else { return .failed(.missingCursor) }
			guard let cursor = ScrollbackRowCursor(object: anchor) else { return .failed(.invalidEntry) }
			let outcome = fetchRowPage(in: context, viewIdentifier: viewIdentifier, before: cursor,
			                           fetchLimit: fetchLimit, limitToDate: limitToDate)
			if case let .page(entries) = outcome {
				return .page(Array(entries.reversed()))
			}
			return outcome
		} catch {
			logger.error("Failed to fetch older entries: \(error.localizedDescription, privacy: .public)")

			return .failed(.read(error.localizedDescription))
		}
	}

	/// Descending rows. Only the boundary bucket is expanded; Core Data cannot
	/// compare object IDs in an ordered predicate, so its permanent URIs break ties here.
	static func fetchRowPage(
		in context: NSManagedObjectContext, viewIdentifier: String, before cursor: ScrollbackRowCursor?,
		fetchLimit: UInt, limitToDate: Date?
	) -> ScrollbackFetchOutcome {
		guard fetchLimit > 0,
		      limitToDate?.timeIntervalSince1970.isFinite != false else { return .failed(.invalidRequest) }
		let limit = Int(clamping: fetchLimit)
		let dateKey = ScrollbackAttribute.createdAt.rawValue
		let idKey = ScrollbackAttribute.entryID.rawValue
		let lineKey = ScrollbackAttribute.lineID.rawValue
		let end = NSNumber(value: (limitToDate ?? .distantFuture).timeIntervalSince1970)
		let base = NSCompoundPredicate(andPredicateWithSubpredicates: [
			readableRows(inView: viewIdentifier),
			NSPredicate(format: "%K < %@", dateKey, end),
		])
		do {
			try context.obtainPermanentIDs(for: Array(context.insertedObjects))
			if let cursor, try rowExists(at: cursor, inView: viewIdentifier, in: context) == false {
				return .failed(.missingCursor)
			}
			let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
			request.sortDescriptors = [NSSortDescriptor(key: dateKey, ascending: false),
			                           NSSortDescriptor(key: idKey, ascending: false),
			                           NSSortDescriptor(key: lineKey, ascending: false)]
			var rows: [(object: NSManagedObject, cursor: ScrollbackRowCursor)] = []
			if let cursor {
				request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [base, rowBucket(cursor)])
				for object in try context.fetch(request) {
					guard let position = ScrollbackRowCursor(object: object) else { return .failed(.invalidEntry) }
					if position.rowURI < cursor.rowURI {
						rows.append((object, position))
					}
				}
			}
			if rows.count < limit {
				request.fetchLimit = limit - rows.count
				if let cursor {
					let older = NSPredicate(
						format: "%K < %@ OR (%K == %@ AND %K < %@) OR (%K == %@ AND %K == %@ AND %K < %@)",
						dateKey, NSNumber(value: cursor.timestamp), dateKey, NSNumber(value: cursor.timestamp),
						idKey, NSNumber(value: cursor.insertionIdentifier), dateKey, NSNumber(value: cursor.timestamp),
						idKey, NSNumber(value: cursor.insertionIdentifier), lineKey, cursor.lineIdentifier
					)
					request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [base, older])
				} else {
					request.predicate = base
				}
				let candidates = try context.fetch(request)
				if let last = candidates.last {
					guard let boundary = ScrollbackRowCursor(object: last) else { return .failed(.invalidEntry) }
					for object in candidates {
						guard let position = ScrollbackRowCursor(object: object) else { return .failed(.invalidEntry) }
						if position.timestamp != boundary.timestamp || position.insertionIdentifier != boundary
							.insertionIdentifier ||
							position.lineIdentifier != boundary.lineIdentifier
						{
							rows.append((object, position))
						}
					}
					request.fetchLimit = 0
					request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [base, rowBucket(boundary)])
					for object in try context.fetch(request) {
						guard let position = ScrollbackRowCursor(object: object) else { return .failed(.invalidEntry) }
						rows.append((object, position))
					}
				}
			}
			rows.sort { $0.cursor > $1.cursor }
			let selected = rows.prefix(limit)
			let entries = selected.compactMap { ScrollbackEntry(managedObject: $0.object) }
			guard entries.count == selected.count else { return .failed(.invalidEntry) }
			return .page(entries)
		} catch { return .failed(.read(error.localizedDescription)) }
	}

	/// Whether the row a cursor names is still where the cursor says.
	private static func rowExists(
		at cursor: ScrollbackRowCursor,
		inView viewIdentifier: String,
		in context: NSManagedObjectContext
	) throws -> Bool {
		guard let uri = URL(string: cursor.rowURI),
		      let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: uri)
		else { return false }
		let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
		request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
			NSPredicate(format: "%K == %@", ScrollbackAttribute.viewID.rawValue, viewIdentifier),
			NSPredicate(format: "SELF == %@", objectID),
		])
		return try context.fetch(request).first.flatMap(ScrollbackRowCursor.init(object:)) == cursor
	}

	/** The rows of a view that can be shown: every column has a value, and the
	 date and the session are ones a line can have.

	 A damaged row is left out here, in the database, rather than after the page
	 was read. It then takes no place in a page, so one never fails the rows
	 around it, and a run of them is not mistaken for the end of history. */
	static func readableRows(inView viewIdentifier: String) -> NSPredicate {
		let dateKey = ScrollbackAttribute.createdAt.rawValue
		let present = [ScrollbackAttribute.entryID, .lineID, .lineData].map {
			NSPredicate(format: "%K != nil", $0.rawValue)
		}
		return NSCompoundPredicate(andPredicateWithSubpredicates: [
			NSPredicate(format: "%K == %@", ScrollbackAttribute.viewID.rawValue, viewIdentifier),
			NSPredicate(format: "%K >= %@", dateKey, NSNumber(value: -Double.greatestFiniteMagnitude)),
			NSPredicate(format: "%K <= %@", dateKey, NSNumber(value: Double.greatestFiniteMagnitude)),
			NSPredicate(format: "%K >= 0", ScrollbackAttribute.sessionID.rawValue),
		] + present)
	}

	static func rowBucket(_ cursor: ScrollbackRowCursor) -> NSPredicate {
		NSPredicate(format: "%K == %@ AND %K == %@ AND %K == %@",
		            ScrollbackAttribute.createdAt.rawValue, NSNumber(value: cursor.timestamp),
		            ScrollbackAttribute.entryID.rawValue, NSNumber(value: cursor.insertionIdentifier),
		            ScrollbackAttribute.lineID.rawValue, cursor.lineIdentifier)
	}
}
