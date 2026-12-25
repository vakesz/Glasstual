// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

private nonisolated let mentionStoreLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "MentionStore"
)

/// The saved list of mentions.
nonisolated struct MentionFile: Codable, Equatable, Sendable {
	static let currentVersion = 1

	var version = currentVersion
	var mentions: [MentionRecord]
}

/** Owns the file the mentions are kept in.

 The file is a binary property list only this user can read, replaced whole on
 every save. A list with nothing in it has no file. A file this build cannot
 read, such as one a newer build wrote, is set aside once under
 ``setAsideName(for:)`` and a new one is started. */
actor MentionStore {
	private let fileURL: URL?
	private let fileManager = FileManager()
	/// Set when an unreadable file could not be moved aside. Saving would
	/// replace it, so every save fails instead.
	private var isUnwritable = false

	/// `nil` keeps nothing, which is what is left when the application has no
	/// support directory.
	init(fileURL: URL?) {
		self.fileURL = fileURL
	}

	/// The name an unreadable file is kept under, beside the list.
	static func setAsideName(for fileURL: URL) -> String {
		fileURL.deletingPathExtension().lastPathComponent + ".unreadable." + fileURL.pathExtension
	}

	private var setAsideURL: URL? {
		fileURL.map { $0.deletingLastPathComponent().appendingPathComponent(Self.setAsideName(for: $0)) }
	}

	/// Where a save is written before it takes the place of the list.
	private var temporaryURL: URL? {
		fileURL.map { $0.deletingLastPathComponent().appendingPathComponent("." + $0.lastPathComponent + ".new") }
	}

	func load() -> [MentionRecord] {
		guard let fileURL else { return [] }
		do {
			let data = try Data(contentsOf: fileURL)
			let file = try PropertyListDecoder().decode(MentionFile.self, from: data)
			guard file.version == MentionFile.currentVersion else {
				throw CocoaError(.fileReadCorruptFile)
			}
			return file.mentions
		} catch CocoaError.fileReadNoSuchFile {
			return []
		} catch {
			setAside(fileURL, because: error)
			return []
		}
	}

	/// Replaces the saved list, or removes the file when `mentions` is empty.
	func save(_ mentions: [MentionRecord]) throws {
		guard let fileURL, let temporaryURL else { return }
		guard isUnwritable == false else {
			throw CocoaError(.fileWriteNoPermission)
		}
		guard mentions.isEmpty == false else {
			try remove(fileURL)
			return
		}
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let data = try encoder.encode(MentionFile(mentions: mentions))
		try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		/* Written beside the list, readable by nobody else from the start, and
		 moved over it, so neither a failed write nor a moment in between shows. */
		try remove(temporaryURL)
		guard fileManager.createFile(atPath: temporaryURL.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
			try? remove(temporaryURL)
			throw CocoaError(.fileWriteUnknown)
		}
		guard rename(temporaryURL.path, fileURL.path) == 0 else {
			let failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
			try? remove(temporaryURL)
			throw failure
		}
	}

	/// Deletes every mention on disk, including a file set aside earlier.
	func erase() throws {
		for url in [fileURL, temporaryURL, setAsideURL].compactMap(\.self) {
			try remove(url)
		}
		isUnwritable = false
	}

	private func remove(_ url: URL) throws {
		do {
			try fileManager.removeItem(at: url)
		} catch CocoaError.fileNoSuchFile {
			return
		}
	}

	private func setAside(_ fileURL: URL, because error: any Error) {
		mentionStoreLogger.error("The saved mentions are unreadable and were set aside: \(error.localizedDescription, privacy: .public)")
		guard let setAsideURL else { return }
		do {
			try remove(setAsideURL)
			try fileManager.moveItem(at: fileURL, to: setAsideURL)
		} catch {
			isUnwritable = true
			mentionStoreLogger.error("Could not set the unreadable mentions aside: \(error.localizedDescription, privacy: .public)")
		}
	}
}
