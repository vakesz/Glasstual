// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

/** The transcript folder the reader chose, held open for as long as the
 process is using it.

 The sandbox grants the folder through a security-scoped bookmark. Main-actor
 state: the settings pane that picks the folder, the logging settings that
 depend on it and the menu item that opens it all run there. */
@MainActor
enum TranscriptFolderAccess {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "TranscriptFolderAccess"
	)

	/// The folder access was granted to, or `nil` when none is chosen or the
	/// chosen one cannot be reached.
	private(set) static var folderURL: URL?

	/// Whether a transcript is actually being written: the setting is on and a
	/// folder the application can still reach has been chosen.
	static var isWritingTranscripts: Bool {
		SettingsKeys.Logging.logToDisk.value && folderURL != nil
	}

	/// Stores the bookmark of a newly chosen folder, or forgets the folder for
	/// `nil`, and takes access to it. Returns what ``start()`` returns.
	static func setBookmark(_ bookmark: Data?) -> Bool {
		stop()

		if let bookmark {
			SettingsKeys.Logging.transcriptFolderBookmark.value = bookmark
		} else {
			SettingsKeys.Logging.transcriptFolderBookmark.reset()
		}
		return start()
	}

	/// Takes access to the chosen folder. Returns whether the choice is usable:
	/// `true` when no folder is chosen or access was taken, `false` when a
	/// chosen folder cannot be reached.
	static func start() -> Bool {
		start(refreshingStaleBookmark: true)
	}

	private static func stop() {
		let existingURL = folderURL
		folderURL = nil

		existingURL?.stopAccessingSecurityScopedResource()
	}

	private static func start(refreshingStaleBookmark: Bool) -> Bool {
		/* Security-scoped access is reference counted, so any previous access has to be
		 released before a new one is taken; launch plus a setting reload both call in. */
		stop()

		let bookmark = SettingsKeys.Logging.transcriptFolderBookmark.value
		guard bookmark.isEmpty == false else { return true }

		var resolvedBookmarkIsStale = true
		let resolvedBookmark: URL

		do {
			resolvedBookmark = try URL(
				resolvingBookmarkData: bookmark,
				options: .withSecurityScope,
				relativeTo: nil,
				bookmarkDataIsStale: &resolvedBookmarkIsStale
			)
		} catch {
			logger.error("Error resolving bookmark for URL: \(error.localizedDescription, privacy: .public)")

			return false
		}

		if resolvedBookmarkIsStale {
			/* A refreshed bookmark that also resolves stale must not recurse. */
			guard refreshingStaleBookmark else {
				return false
			}

			var newBookmark: Data?

			if resolvedBookmark.startAccessingSecurityScopedResource() {
				newBookmark = try? resolvedBookmark.bookmarkData(
					options: .withSecurityScope,
					includingResourceValuesForKeys: nil,
					relativeTo: nil
				)
				resolvedBookmark.stopAccessingSecurityScopedResource()
			}

			guard let newBookmark else {
				return false
			}

			SettingsKeys.Logging.transcriptFolderBookmark.value = newBookmark

			return start(refreshingStaleBookmark: false)
		}

		/* Record the URL only once access succeeded so that a later stop stays balanced. */
		guard resolvedBookmark.startAccessingSecurityScopedResource() else {
			logger.error("Failed to access bookmark")

			return false
		}

		folderURL = resolvedBookmark

		return true
	}
}
