// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/// A database position, never an archive key or a transcript display identifier.
nonisolated struct ScrollbackRowCursor: Codable, Equatable, Sendable {
	let timestamp: TimeInterval
	let insertionIdentifier: Int64
	let lineIdentifier: String
	let rowURI: String
}

nonisolated extension ScrollbackRowCursor: Comparable {
	static func < (left: Self, right: Self) -> Bool {
		(left.timestamp, left.insertionIdentifier, left.lineIdentifier, left.rowURI)
			< (right.timestamp, right.insertionIdentifier, right.lineIdentifier, right.rowURI)
	}

	init?(object: NSManagedObject) {
		guard !object.objectID.isTemporaryID,
		      let date = object.value(forKey: ScrollbackAttribute.createdAt.rawValue) as? NSNumber,
		      let identifier = object.value(forKey: ScrollbackAttribute.entryID.rawValue) as? NSNumber,
		      let line = object.value(forKey: ScrollbackAttribute.lineID.rawValue) as? String,
		      date.doubleValue.isFinite else { return nil }
		self.init(timestamp: date.doubleValue, insertionIdentifier: identifier.int64Value,
		          lineIdentifier: line, rowURI: object.objectID.uriRepresentation().absoluteString)
	}
}
