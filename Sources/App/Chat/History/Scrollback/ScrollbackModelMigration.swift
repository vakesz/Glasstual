// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/** Brings an existing history store up to the schema this build writes, once,
 under the rules automatic migration would break: it is disabled for this
 store, so nothing infers a mapping and nothing changes the file in place.

 The upgrade copies every row into a new store beside the old one, filling the
 searchable columns and the message identifier from each row's archive as it
 goes, checks the row count, and only then replaces the old store with the copy. Until that last step the
 old store is untouched, so a failure or a crash at any point leaves history
 exactly as it was, and the next launch discards the half-built copy and starts
 again. A row whose archive cannot be read is copied with empty search columns
 and no message identifier: it stays in history and is neither searchable nor
 redactable, and it never fails the upgrade. */
nonisolated enum ScrollbackModelMigration {
	/// The working copy an upgrade builds beside the store. The name is the one
	/// the index-only upgrade used, so a copy an earlier build left is found and
	/// dealt with by the same rule.
	static func workingCopyURL(for url: URL) -> URL {
		url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).indexing.sqlite")
	}

	/// - Parameter progress: Told the fraction of rows copied, from 0 to 1, as
	///   the copy advances. Never called when there is nothing to upgrade.
	static func upgradeIfNeeded(
		at url: URL,
		versions: ScrollbackModelVersions,
		using coordinator: NSPersistentStoreCoordinator,
		options: [AnyHashable: Any],
		progress: (@Sendable (Double) -> Void)? = nil
	) throws {
		let files = ScrollbackDatabaseFiles(url: url)
		guard files.exists else { return }
		guard files.isForeign == false else { throw CocoaError(.fileReadCorruptFile) }
		let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
			type: .sqlite, at: url, options: options
		)
		let temporaryURL = workingCopyURL(for: url)
		if versions.current.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
			// A previous process may have stopped after replacement but before
			// removing its working copy. Keep that copy if row counts disagree.
			let workingCopy = ScrollbackDatabaseFiles(url: temporaryURL)
			if workingCopy.exists,
			   let storedCount = try? ScrollbackRowCopy.rowCount(at: url, model: versions.current, options: options)
			{
				let temporaryCount = workingCopy.isForeign ? nil : try? ScrollbackRowCopy.rowCount(
					at: temporaryURL,
					model: versions.current,
					options: options
				)
				if temporaryCount == nil || temporaryCount == storedCount {
					_ = ScrollbackRowCopy.discard(at: temporaryURL, using: coordinator, options: options)
				}
			}
			return
		}
		// Unknown schemas remain untouched, and are refused before Core Data is
		// asked to open them.
		guard let source = versions.olderThanCurrent.first(where: {
			$0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
		}) else { throw CocoaError(.persistentStoreIncompatibleVersionHash) }

		// The source is still intact, so any copy interrupted before replacement
		// is safe to discard and rebuild.
		guard ScrollbackRowCopy.discard(at: temporaryURL, using: coordinator, options: options) else {
			throw CocoaError(.fileWriteUnknown)
		}
		var preserveTemporaryCopy = false
		defer {
			if !preserveTemporaryCopy {
				_ = ScrollbackRowCopy.discard(at: temporaryURL, using: coordinator, options: options)
			}
		}

		let sourceCount = try ScrollbackRowCopy.rowCount(at: url, model: source, options: options)
		progress?(0)
		defer { progress?(1) }
		try ScrollbackRowCopy.copyRows(
			from: url, sourceModel: source, to: temporaryURL, destinationModel: versions.current,
			options: options, expectedCount: sourceCount, progress: { progress?(min($0, 0.99)) }
		)
		guard try ScrollbackRowCopy.rowCount(at: temporaryURL, model: versions.current, options: options) == sourceCount else {
			throw CocoaError(.persistentStoreIncompleteSave)
		}
		// If replacement or the destination read fails, retain the checked
		// temporary copy as a recovery source.
		preserveTemporaryCopy = true
		try coordinator.replacePersistentStore(
			at: url, destinationOptions: options,
			withPersistentStoreFrom: temporaryURL, sourceOptions: options, type: .sqlite
		)
		guard try ScrollbackRowCopy.rowCount(at: url, model: versions.current, options: options) == sourceCount else {
			throw CocoaError(.persistentStoreIncompleteSave)
		}
		preserveTemporaryCopy = false
	}
}
