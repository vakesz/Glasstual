// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

/// The saved list of mentions.
nonisolated struct MentionFile: Codable, Equatable, Sendable {
	static let currentVersion = 1

	var version = currentVersion
	var mentions: [MentionRecord]
}

/** Owns the file the mentions are kept in.

 A list with nothing in it has no file. A file this build cannot read is
 deleted and the list starts empty: a copy kept of it would outlive the
 conversations in it and the setting. */
actor MentionStore {
	/// Room for a full list of the longest messages.
	private static let maximumFileSize = 32 * 1024 * 1024

	private static let logger = Logger(subsystem: LogSubsystem.current, category: "MentionStore")

	private let file: PrivateFile?

	/// `nil` keeps nothing, which is what is left when the application has no
	/// support directory.
	init(fileURL: URL?) {
		file = fileURL.map { PrivateFile(url: $0, maximumSize: Self.maximumFileSize) }
	}

	func load() -> [MentionRecord] {
		do {
			guard let contents = try file?.read(MentionFile.self) else { return [] }
			guard contents.version == MentionFile.currentVersion else {
				throw CocoaError(.fileReadCorruptFile)
			}
			return contents.mentions
		} catch {
			Self.logger.error("The saved mentions are unreadable and are deleted: \(error.localizedDescription, privacy: .public)")
			do {
				try file?.delete()
			} catch {
				Self.logger.error("Could not delete the unreadable mentions: \(error.localizedDescription, privacy: .public)")
			}
			return []
		}
	}

	/// Replaces the saved list, or removes the file when `mentions` is empty.
	func save(_ mentions: [MentionRecord]) throws {
		guard mentions.isEmpty == false else {
			try file?.delete()
			return
		}
		try file?.write(MentionFile(mentions: mentions))
	}
}
