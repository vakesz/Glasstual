// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The files one SQLite store is made of: the database and the two SQLite
 keeps beside it while it is in use. */
nonisolated struct ScrollbackDatabaseFiles: Sendable {
	let url: URL

	private static let suffixes = ["", "-wal", "-shm"]

	/// The database first.
	private var all: [URL] {
		Self.suffixes.map { URL(fileURLWithPath: url.path + $0) }
	}

	/// Whether the database itself is there.
	var exists: Bool {
		FileManager.default.fileExists(atPath: url.path)
	}

	/// Whether anything of the store is left, a stray sidecar included.
	var hasRemnants: Bool {
		all.contains { FileManager.default.fileExists(atPath: $0.path) }
	}

	/** Whether the file is there and is certainly no SQLite database.

	 Asked before the file is handed to Core Data, which would report the same
	 only after opening it. An empty file is a database SQLite has yet to
	 write, so it is not one of these. */
	var isForeign: Bool {
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
		guard isDirectory.boolValue == false else { return true }
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let header = try? handle.read(upToCount: 16), header.isEmpty == false else { return false }
		return header != Data("SQLite format 3\0".utf8)
	}

	/// Removes the files. Reports whether none is left. A folder in their
	/// place is not this store's, and is left alone.
	func remove() -> Bool {
		for file in all {
			var isDirectory: ObjCBool = false
			guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else { continue }
			guard isDirectory.boolValue == false, (try? FileManager.default.removeItem(at: file)) != nil else { return false }
		}
		return true
	}

	/// The folder, among the support files, unreadable databases are moved to.
	static let setAsideFolderName = "Unreadable History"

	/// Moves the files into a folder of their own in `directory`, named after
	/// the moment it was done.
	func setAside(inDirectory directory: String) throws {
		let stamp = Date().formatted(
			.verbatim(
				"\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
				timeZone: .current,
				calendar: Calendar(identifier: .gregorian)
			)
		)
		let folder = URL(fileURLWithPath: directory, isDirectory: true)
			.appendingPathComponent(Self.setAsideFolderName, isDirectory: true)
			.appendingPathComponent(stamp, isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try move(into: folder)
	}

	/// Moves the files into `directory`. If one cannot be moved, those that
	/// were are moved back before the error is thrown.
	func move(into directory: URL) throws {
		var moved: [(from: URL, to: URL)] = []
		do {
			for file in all where FileManager.default.fileExists(atPath: file.path) {
				let destination = directory.appendingPathComponent(file.lastPathComponent)
				try FileManager.default.moveItem(at: file, to: destination)
				moved.append((file, destination))
			}
		} catch {
			for (from, to) in moved.reversed() {
				try? FileManager.default.moveItem(at: to, to: from)
			}
			throw error
		}
	}

	/// Waits until what was written to the files is on the disk itself.
	func synchronize() throws {
		for file in all where FileManager.default.fileExists(atPath: file.path) {
			let handle = try FileHandle(forUpdating: file)
			defer { try? handle.close() }
			guard fcntl(handle.fileDescriptor, F_FULLFSYNC) != -1 else { throw CocoaError(.fileWriteUnknown) }
		}
	}
}
