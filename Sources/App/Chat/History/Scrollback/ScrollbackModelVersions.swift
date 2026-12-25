// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/// Locates the compiled scrollback model in the app bundle rather than the
/// current process bundle, which is different in tests and helper processes.
private final nonisolated class ScrollbackModelBundleToken {} // nonisolated: immutable

/** The four schemas a scrollback store has had, and the one this build writes.

 - Unindexed: the shipped entity, with no indexes.
 - Indexed: the same entity with the query indexes. Core Data excludes indexes
 from an entity's version hash, so a version modifier tells the two apart.
 - Searchable: the indexed entity with the plain-text columns a search reads
 (``ScrollbackSearchFields``).
 - Current: the searchable entity with the message identifier as an indexed
 column, so a redaction reads only the rows it names. This is the schema this
 build opens.

 A group of values rather than a tuple, because the migration names each of
 them. */
nonisolated struct ScrollbackModelVersions {
	let unindexed: NSManagedObjectModel
	let indexed: NSManagedObjectModel
	let searchable: NSManagedObjectModel
	let current: NSManagedObjectModel

	/// The schemas older than the current one, newest first: the order an
	/// existing store is matched against.
	var olderThanCurrent: [NSManagedObjectModel] {
		[searchable, indexed, unindexed]
	}
}

nonisolated extension ScrollbackModelVersions {
	private static let indexedVersion = "GlasstualScrollbackIndexesV1"
	private static let searchableVersion = "GlasstualScrollbackSearchV2"
	private static let messageLookupVersion = "GlasstualScrollbackMessageIDV3"

	static func loadUnindexedModel() throws -> NSManagedObjectModel {
		guard let modelURL = Bundle(for: ScrollbackModelBundleToken.self)
			.url(forResource: ScrollbackQueries.modelName, withExtension: "momd"),
			let model = NSManagedObjectModel(contentsOf: modelURL)
		else { throw CocoaError(.fileNoSuchFile) }
		return model
	}

	static func indexedModel(from unindexedModel: NSManagedObjectModel) throws -> NSManagedObjectModel {
		guard let model = unindexedModel.copy() as? NSManagedObjectModel,
		      let entity = model.entitiesByName[ScrollbackQueries.entityName]
		else { throw CocoaError(.persistentStoreInvalidType) }

		func index(_ name: String, _ attributes: [ScrollbackAttribute]) throws -> NSFetchIndexDescription {
			let elements = try attributes.map { attribute in
				guard let property = entity.propertiesByName[attribute.rawValue] else {
					throw CocoaError(.persistentStoreInvalidType)
				}
				return NSFetchIndexElementDescription(property: property, collationType: .binary)
			}
			return NSFetchIndexDescription(name: name, elements: elements)
		}

		entity.indexes = try [
			index("byViewAndDate", [.viewID, .createdAt, .entryID, .lineID]),
			index("byViewAndLine", [.viewID, .lineID]),
			index("byViewAndEntry", [.viewID, .entryID]),
		]
		entity.versionHashModifier = indexedVersion
		return model
	}

	/// The indexed schema plus the plain-text columns a search reads.
	static func searchableModel(from indexedModel: NSManagedObjectModel) throws -> NSManagedObjectModel {
		guard let model = indexedModel.copy() as? NSManagedObjectModel,
		      let entity = model.entitiesByName[ScrollbackQueries.entityName]
		else { throw CocoaError(.persistentStoreInvalidType) }

		let columns = [ScrollbackAttribute.plainText, .sender, .searchText].map { attribute in
			let description = NSAttributeDescription()
			description.name = attribute.rawValue
			description.attributeType = .stringAttributeType
			description.isOptional = true
			return description
		}
		entity.properties += columns
		entity.versionHashModifier = searchableVersion
		return model
	}

	/// The searchable schema plus the message identifier, indexed with the view.
	static func messageLookupModel(from searchableModel: NSManagedObjectModel) throws -> NSManagedObjectModel {
		guard let model = searchableModel.copy() as? NSManagedObjectModel,
		      let entity = model.entitiesByName[ScrollbackQueries.entityName],
		      let view = entity.propertiesByName[ScrollbackAttribute.viewID.rawValue]
		else { throw CocoaError(.persistentStoreInvalidType) }

		let column = NSAttributeDescription()
		column.name = ScrollbackAttribute.messageID.rawValue
		column.attributeType = .stringAttributeType
		column.isOptional = true
		entity.properties += [column]
		entity.indexes += [NSFetchIndexDescription(name: "byViewAndMessage", elements: [
			NSFetchIndexElementDescription(property: view, collationType: .binary),
			NSFetchIndexElementDescription(property: column, collationType: .binary),
		])]
		entity.versionHashModifier = messageLookupVersion
		return model
	}

	/// Every schema, built from the compiled model.
	static func load() throws -> ScrollbackModelVersions {
		let unindexed = try loadUnindexedModel()
		let indexed = try indexedModel(from: unindexed)
		let searchable = try searchableModel(from: indexed)
		return try ScrollbackModelVersions(
			unindexed: unindexed, indexed: indexed, searchable: searchable,
			current: messageLookupModel(from: searchable)
		)
	}
}
