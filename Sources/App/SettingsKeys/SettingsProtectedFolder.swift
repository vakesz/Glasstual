// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The owner-only folder recovery files are written into.

 Every file lands whole or not at all: it is written to a hidden temporary
 file that is already private, flushed, and only then moved into place. */
nonisolated struct SettingsProtectedFolder: Sendable {
	struct File: Sendable {
		let url: URL
		let created: Date
	}

	/// How many files of each kind are kept.
	static let retentionCount = 5

	let url: URL

	/// The regular property lists whose names start with `prefix`, newest first.
	func files(prefix: String) throws -> [File] {
		guard FileManager.default.fileExists(atPath: url.path) else { return [] }
		return try FileManager.default.contentsOfDirectory(
			at: url, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
			options: [.skipsHiddenFiles]
		).filter { $0.pathExtension == "plist" && $0.lastPathComponent.hasPrefix(prefix) }
			.compactMap { url in
				let values = try url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
				guard values.isSymbolicLink != true, values.isRegularFile == true else { return nil }
				return File(url: url, created: values.creationDate ?? .distantPast)
			}
			.sorted { first, second in
				// The filename settles two files written within one timestamp.
				guard first.created == second.created else { return first.created > second.created }
				return first.url.lastPathComponent > second.url.lastPathComponent
			}
	}

	/// Removes the oldest files with `prefix` until `retentionCount` are left,
	/// one of which is always `written`, the file just added.
	func prune(prefix: String, keeping written: URL) throws {
		let others = try files(prefix: prefix).filter { $0.url.lastPathComponent != written.lastPathComponent }
		for expired in others.dropFirst(Self.retentionCount - 1) {
			try FileManager.default.removeItem(at: expired.url)
		}
	}

	func write(_ data: Data, named name: String) throws -> URL {
		let files = FileManager.default
		try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		guard try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
			throw CocoaError(.fileWriteNoPermission)
		}
		try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
		let destination = url.appendingPathComponent(name)
		let temporary = url.appendingPathComponent(".\(UUID().uuidString).tmp")
		guard files.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
			throw CocoaError(.fileWriteUnknown)
		}
		defer { try? files.removeItem(at: temporary) }
		try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
		let handle = try FileHandle(forWritingTo: temporary)
		do {
			try handle.write(contentsOf: data)
			try handle.synchronize()
			try handle.close()
		} catch {
			try? handle.close()
			throw error
		}
		try files.moveItem(at: temporary, to: destination)
		return destination
	}
}
