// Copyright (c) 2016 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation
import IRCProtocol
import os

nonisolated extension ScrollbackQueries {
	@discardableResult
	static func insert(_ chatLine: ScrollbackEntry, in context: NSManagedObjectContext, entryIdentifier: UInt) -> Bool {
		guard let entity = NSEntityDescription.entity(forEntityName: entityName, in: context) else {
			logger.error("The \(entityName, privacy: .public) entity is missing")

			return false
		}

		let entry = NSManagedObject(entity: entity, insertInto: context)

		entry.setValue(
			NSNumber(value: entryIdentifier),
			forKey: ScrollbackAttribute.entryID.rawValue
		)
		/* The line's own timestamp, not the moment it reached the database: reads
		 both sort and filter on this column, and a chat-history replay inserts
		 lines that are hours old. */
		entry.setValue(
			NSNumber(value: chatLine.creationDate),
			forKey: ScrollbackAttribute.createdAt.rawValue
		)
		entry.setValue(chatLine.viewIdentifier, forKey: ScrollbackAttribute.viewID.rawValue)
		entry.setValue(chatLine.data, forKey: ScrollbackAttribute.lineData.rawValue)
		chatLine.writeDerivedColumns(to: entry)
		entry.setValue(chatLine.uniqueIdentifier, forKey: ScrollbackAttribute.lineID.rawValue)
		entry.setValue(
			NSNumber(value: chatLine.sessionIdentifier),
			forKey: ScrollbackAttribute.sessionID.rawValue
		)
		return true
	}

	static func replace(_ entry: ScrollbackEntry, in context: NSManagedObjectContext) -> ScrollbackReplacementOutcome {
		let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
		request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
			NSPredicate(format: "%K == %@", ScrollbackAttribute.viewID.rawValue, entry.viewIdentifier),
			NSPredicate(format: "%K == %@", ScrollbackAttribute.lineID.rawValue, entry.uniqueIdentifier),
		])
		do {
			let rows = try context.fetch(request)
			guard !rows.isEmpty else { return .missing }
			for row in rows {
				// Preserve physical cursors and insertion order already handed to views.
				row.setValue(entry.data, forKey: ScrollbackAttribute.lineData.rawValue)
				// A labelled echo learns its server message identifier here.
				entry.writeDerivedColumns(to: row)
			}
			return .replaced
		} catch { return .failed(error.localizedDescription) }
	}

	/** Overwrites the stored payload of the line `messageIdentifier` names in one
	 view with the line redacted, so the deleted text does not stay in the
	 database.

	 The identifier is a column beside the payload, indexed with the view, so
	 only the rows that carry it are read. The column compares bytes, as
	 ``MessageIdentifierKey`` does, and each match is still checked against its
	 archive before it is overwritten. The row keeps its cursor, order, line
	 identity and message identifier: only `lineData` and the search columns
	 change. */
	static func redact(
		messageIdentifier: String,
		viewIdentifier: String,
		in context: NSManagedObjectContext
	) -> ScrollbackRedactionOutcome {
		do {
			let line = try rewriteLines(messageIdentifier: messageIdentifier, viewIdentifier: viewIdentifier, in: context) {
				$0.redact()
				return true
			}
			return line.map { .redacted($0) } ?? .missing
		} catch { return .failed(error.localizedDescription) }
	}

	/** Applies `update` to the reactions of the stored line `messageIdentifier`
	 names in one view.

	 The line is read and written back in one turn of the context, so what
	 another change made of it in the meantime, a redaction above all, is never
	 overwritten with an older copy. */
	static func updateReactions(
		_ update: ReactionUpdate,
		messageIdentifier: String,
		viewIdentifier: String,
		in context: NSManagedObjectContext
	) -> ScrollbackReplacementOutcome {
		do {
			let line = try rewriteLines(messageIdentifier: messageIdentifier, viewIdentifier: viewIdentifier, in: context) {
				$0.apply(update)
			}
			return line == nil ? .missing : .replaced
		} catch { return .failed(error.localizedDescription) }
	}

	/// Lets `change` edit every stored line of the view that carries the message
	/// identifier, and answers with the first of them as it is stored now. A
	/// row is written only where `change` reports that the line changed.
	private static func rewriteLines(
		messageIdentifier: String,
		viewIdentifier: String,
		in context: NSManagedObjectContext,
		change: (inout ChatLine) -> Bool
	) throws -> ChatLine? {
		guard messageIdentifier.isEmpty == false else { return nil }
		let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
		request.predicate = NSPredicate(
			format: "%K == %@ AND %K == %@",
			ScrollbackAttribute.viewID.rawValue, viewIdentifier,
			ScrollbackAttribute.messageID.rawValue, messageIdentifier
		)
		request.includesPendingChanges = true
		var firstLine: ChatLine?
		for row in try context.fetch(request) {
			guard let data = row.value(forKey: ScrollbackAttribute.lineData.rawValue) as? Data,
			      var line = ChatLine(data: data),
			      MessageIdentifierKey.equal(line.messageIdentifier, messageIdentifier)
			else { continue }
			if change(&line) {
				guard let encoded = try? PropertyListEncoder().encode(ChatLineStoredPayload(line: line)) else {
					throw CocoaError(.coderInvalidValue)
				}
				row.setValue(encoded, forKey: ScrollbackAttribute.lineData.rawValue)
				// The search columns follow the archive, so a deleted text leaves both.
				ScrollbackSearchFields(line: line).write(to: row)
			}
			firstLine = firstLine ?? line
		}
		return firstLine
	}

	@discardableResult
	static func quickSave(_ context: NSManagedObjectContext) -> ScrollbackSaveOutcome {
		guard context.hasChanges else { return .saved }

		do {
			try context.save()
		} catch {
			logger.error("Failed to perform save: \(error.localizedDescription, privacy: .public)")
			return .failed(error.localizedDescription)
		}
		return .saved
	}
}
