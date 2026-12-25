// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CoreData
import Foundation
import os

/** Moves the history database from one folder to another, once, without ever
 leaving the person with less than they had.

 The rows are copied into a working file beside the destination, marked with
 the identity and row count of the database they came from, checked, put in
 place and checked again. Only then is the old database deleted, and only if
 it still is what was copied.

 One rule makes every interruption safe: the new database is never opened for
 use while the working file exists. A working file therefore says that the old
 database is complete and the new one holds nothing of value, so the next
 launch starts over. Whatever fails, the old database is opened instead and
 the move is tried again at the next launch. */
nonisolated struct ScrollbackStoreRelocation {
	/// The points a move can fail at, for a test that has to make it fail there.
	enum Step: CaseIterable, Sendable {
		case copy, mark, verifyCopy, replace, verifyMoved, discardCopy, discardNew, deleteOld
	}

	static let sourceIdentifierKey = "GlasstualMovedFromStoreUUID"
	static let sourceRowCountKey = "GlasstualMovedRowCount"

	private static let logger = Logger(subsystem: LogSubsystem.current, category: "ScrollbackStoreRelocation")

	private let old: ScrollbackDatabaseFiles
	private let new: ScrollbackDatabaseFiles
	private let working: ScrollbackDatabaseFiles
	private let progress: (@Sendable (Double) -> Void)?
	private let willPerform: @Sendable (Step) throws -> Void
	private let options = ScrollbackQueries.storeOptions

	init(
		filename: String,
		from previousDirectory: String,
		to directory: String,
		progress: (@Sendable (Double) -> Void)? = nil,
		willPerform: @escaping @Sendable (Step) throws -> Void = { _ in }
	) {
		let destination = URL(fileURLWithPath: directory, isDirectory: true)
		old = ScrollbackDatabaseFiles(
			url: URL(fileURLWithPath: previousDirectory, isDirectory: true).appendingPathComponent(filename)
		)
		new = ScrollbackDatabaseFiles(url: destination.appendingPathComponent(filename))
		working = ScrollbackDatabaseFiles(url: Self.workingURL(for: destination.appendingPathComponent(filename)))
		self.progress = progress
		self.willPerform = willPerform
	}

	static func workingURL(for url: URL) -> URL {
		url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).moving.sqlite")
	}

	/// Moves the database if it is still to be moved, and answers the one to open.
	func databaseURL() -> URL {
		guard old.exists else {
			if working.hasRemnants {
				/* A move only ends without its working file, so the old database
				 was taken away by something else. The working file may be the
				 only copy of its rows: it stays. */
				Self.logger.error("The history that was being moved is gone; its working copy is kept")
			}
			return new.url
		}
		guard let versions = try? ScrollbackModelVersions.load() else { return old.url }
		if new.exists, working.hasRemnants == false {
			deleteOldIfMoved(versions)
			return new.url
		}
		guard let source = try? describeOld(versions) else {
			/* Opening it reports what is wrong with it. An unfinished move is
			 left as it is: it may hold rows the damaged database no longer does. */
			return old.url
		}
		if holds(new, moreThan: source, versions) {
			Self.logger.error("The moved history holds lines the old one does not; both are kept")
			return new.url
		}
		guard discardNew(), discard(working) else { return old.url }
		return move(source, versions)
	}

	private func move(_ source: Source, _ versions: ScrollbackModelVersions) -> URL {
		progress?(0)
		defer { progress?(1) }
		do {
			try copy(source, versions)
			try willPerform(.replace)
			try NSPersistentStoreCoordinator(managedObjectModel: versions.current).replacePersistentStore(
				at: new.url, destinationOptions: options,
				withPersistentStoreFrom: working.url, sourceOptions: options, type: .sqlite
			)
			try willPerform(.verifyMoved)
			try verify(new, holds: source, versions)
			try new.synchronize()
		} catch {
			Self.logger.error("Could not move history; it stays where it is: \(error.localizedDescription, privacy: .public)")
			/* The new database first: while the working file is there, the next
			 launch knows that the new one is void. */
			if discardNew() {
				_ = discard(working)
			}
			return old.url
		}
		guard (try? willPerform(.discardCopy)) != nil, discard(working) else {
			Self.logger.error("Could not remove the working copy of the moved history; moving it again at the next launch")
			return old.url
		}
		deleteOldIfMoved(versions)
		return new.url
	}

	private func copy(_ source: Source, _ versions: ScrollbackModelVersions) throws {
		try willPerform(.copy)
		let progress = progress
		try ScrollbackRowCopy.copyRows(
			from: old.url, sourceModel: source.model, to: working.url, destinationModel: versions.current,
			options: options, expectedCount: source.rowCount, progress: { progress?(min($0, 0.99)) }
		)
		try willPerform(.mark)
		var metadata = try metadata(of: working)
		metadata[Self.sourceIdentifierKey] = source.identifier
		metadata[Self.sourceRowCountKey] = source.rowCount
		try NSPersistentStoreCoordinator.setMetadata(metadata, type: .sqlite, at: working.url, options: options)
		try willPerform(.verifyCopy)
		try verify(working, holds: source, versions)
	}

	// MARK: - Checks

	/// What the old database is, and the schema it is read with.
	private struct Source {
		let identifier: String
		let rowCount: Int
		let model: NSManagedObjectModel
	}

	private func describeOld(_ versions: ScrollbackModelVersions) throws -> Source {
		guard old.isForeign == false else { throw CocoaError(.fileReadCorruptFile) }
		let metadata = try metadata(of: old)
		guard let model = ([versions.current] + versions.olderThanCurrent).first(where: {
			$0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
		}), let identifier = metadata[NSStoreUUIDKey] as? String
		else { throw CocoaError(.persistentStoreIncompatibleVersionHash) }
		return try Source(
			identifier: identifier,
			rowCount: ScrollbackRowCopy.rowCount(at: old.url, model: model, options: options),
			model: model
		)
	}

	private func verify(_ files: ScrollbackDatabaseFiles, holds source: Source, _ versions: ScrollbackModelVersions) throws {
		guard try isMarked(files, asCopyOf: source),
		      try ScrollbackRowCopy.rowCount(at: files.url, model: versions.current, options: options) == source.rowCount
		else { throw CocoaError(.persistentStoreIncompleteSave) }
	}

	private func isMarked(_ files: ScrollbackDatabaseFiles, asCopyOf source: Source) throws -> Bool {
		let metadata = try metadata(of: files)
		return metadata[Self.sourceIdentifierKey] as? String == source.identifier
			&& metadata[Self.sourceRowCountKey] as? Int == source.rowCount
	}

	/** Whether the new database has more rows than the old one, which a copy
	 never has. It then was in use, against the rule, and is not void. */
	private func holds(_ files: ScrollbackDatabaseFiles, moreThan source: Source, _ versions: ScrollbackModelVersions) -> Bool {
		guard files.exists, files.isForeign == false, let metadata = try? metadata(of: files),
		      versions.current.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata),
		      let rowCount = try? ScrollbackRowCopy.rowCount(at: files.url, model: versions.current, options: options)
		else { return false }
		return rowCount > source.rowCount
	}

	private func metadata(of files: ScrollbackDatabaseFiles) throws -> [String: Any] {
		try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: files.url, options: options)
	}

	// MARK: - Removal

	private func discardNew() -> Bool {
		(try? willPerform(.discardNew)) != nil && discard(new)
	}

	private func discard(_ files: ScrollbackDatabaseFiles) -> Bool {
		guard let versions = try? ScrollbackModelVersions.load() else { return false }
		return ScrollbackRowCopy.discard(
			at: files.url,
			using: NSPersistentStoreCoordinator(managedObjectModel: versions.current),
			options: options
		)
	}

	/// Deletes the old database if the new one says it is a copy of it, and it
	/// has not been written since. An older build may have used it.
	private func deleteOldIfMoved(_ versions: ScrollbackModelVersions) {
		guard let source = try? describeOld(versions), (try? isMarked(new, asCopyOf: source)) == true else {
			Self.logger.error("History is left in its old place too: it is not what was moved")
			return
		}
		guard (try? willPerform(.deleteOld)) != nil, discard(old) else {
			Self.logger.error("Could not delete history from its old place; trying again at the next launch")
			return
		}
	}
}
