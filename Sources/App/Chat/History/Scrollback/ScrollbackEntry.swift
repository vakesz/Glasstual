// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/// The columns of the `ScrollbackEntry` entity. The raw values are the attribute
/// names in `ScrollbackStorageModel`, so a store written with other spellings —
/// any 1.x database — refuses to open rather than being migrated.
nonisolated enum ScrollbackAttribute: String {
	case createdAt
	case entryID
	case lineData
	case lineID
	case sessionID
	case viewID
	/// The searchable columns the second schema added beside `lineData`.
	case plainText
	case sender
	case searchText
	/// The IRCv3 message identifier the fourth schema copies out of `lineData`,
	/// so a redaction finds its row through an index.
	case messageID
}

/// The value stored in Core Data between the archive and application models.
nonisolated struct ScrollbackEntry: Sendable {
	let data: Data
	let uniqueIdentifier: String
	let viewIdentifier: String
	let sessionIdentifier: UInt
	let creationDate: TimeInterval
	let cursor: ScrollbackRowCursor?
	/// The plain text written beside the archive so the row can be searched.
	/// `nil` on an entry read back from the store: nothing that shows a row
	/// needs it, and writing such an entry leaves the row's own text alone.
	let search: ScrollbackSearchFields?
	/// The line's IRCv3 message identifier, written beside the archive so a
	/// redaction can find the row without reading the view. Never empty.
	let messageIdentifier: String?

	init(
		lineData data: Data,
		uniqueIdentifier: String,
		viewIdentifier: String,
		sessionIdentifier: UInt,
		creationDate: TimeInterval,
		cursor: ScrollbackRowCursor? = nil,
		search: ScrollbackSearchFields? = .empty,
		messageIdentifier: String? = nil
	) {
		self.data = data
		self.uniqueIdentifier = uniqueIdentifier
		self.viewIdentifier = viewIdentifier
		self.sessionIdentifier = sessionIdentifier
		self.creationDate = creationDate
		self.cursor = cursor
		self.search = search
		self.messageIdentifier = messageIdentifier?.isEmpty == false ? messageIdentifier : nil
	}

	/// `nil` for a row that lacks a column or holds a value none can have.
	/// A date before 1970 is a date like any other: servers send them.
	init?(managedObject: NSManagedObject) {
		guard
			let data = managedObject.value(forKey: ScrollbackAttribute.lineData.rawValue) as? Data,
			let uniqueIdentifier = managedObject.value(
				forKey: ScrollbackAttribute.lineID.rawValue
			) as? String,
			let viewIdentifier = managedObject.value(
				forKey: ScrollbackAttribute.viewID.rawValue
			) as? String,
			let sessionNumber = managedObject.value(
				forKey: ScrollbackAttribute.sessionID.rawValue
			) as? NSNumber,
			let sessionIdentifier = UInt(exactly: sessionNumber.int64Value),
			let creationNumber = managedObject.value(
				forKey: ScrollbackAttribute.createdAt.rawValue
			) as? NSNumber,
			case let creationDate = creationNumber.doubleValue,
			creationDate.isFinite
		else {
			return nil
		}

		self.data = data
		self.uniqueIdentifier = uniqueIdentifier
		self.viewIdentifier = viewIdentifier
		self.sessionIdentifier = sessionIdentifier
		self.creationDate = creationDate
		cursor = ScrollbackRowCursor(object: managedObject)
		search = nil
		messageIdentifier = managedObject.entity.propertiesByName[ScrollbackAttribute.messageID.rawValue] == nil
			? nil
			: managedObject.value(forKey: ScrollbackAttribute.messageID.rawValue) as? String
	}

	/// Writes the columns derived from the line beside its archive: the search
	/// text and the message identifier.
	func writeDerivedColumns(to object: NSManagedObject) {
		search?.write(to: object)
		object.setValue(messageIdentifier, forKey: ScrollbackAttribute.messageID.rawValue)
	}
}
