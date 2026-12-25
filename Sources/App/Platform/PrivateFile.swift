// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** A small property list that is nobody else's business.

 Only its owner can read it, it is replaced whole on every write, and it stays
 out of backups, where a copy would outlive the file. It is a binary property
 list, because XML cannot hold the control codes of formatted text. The actor
 that owns the contents makes the calls, one at a time. */
nonisolated struct PrivateFile: Sendable {
	let url: URL
	/// More than any file its owner writes. A larger one is not read.
	let maximumSize: Int

	/// Where a write is prepared. One left by a crash goes at the next read or
	/// write.
	private var temporaryURL: URL {
		url.appendingPathExtension("tmp")
	}

	/// What the file holds, or `nil` without one. It is read only if it is a
	/// plain file of a plausible size: neither a link nor a pipe in its place is
	/// followed or waited for.
	func read<Contents: Decodable>(_ type: Contents.Type) throws -> Contents? {
		try? Self.remove(temporaryURL)
		let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
		guard descriptor >= 0 else {
			if errno == ENOENT {
				return nil
			}
			throw Self.lastError()
		}
		let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		defer { try? handle.close() }

		var status = stat()
		guard fstat(descriptor, &status) == 0 else { throw Self.lastError() }
		guard status.st_mode & S_IFMT == S_IFREG, status.st_size <= maximumSize else {
			throw CocoaError(.fileReadCorruptFile)
		}

		let data = try handle.read(upToCount: maximumSize) ?? Data()
		return try PropertyListDecoder().decode(type, from: data)
	}

	/// Makes `contents` everything the file holds.
	func write(_ contents: some Encodable) throws {
		let encoder = PropertyListEncoder()
		encoder.outputFormat = .binary
		let data = try encoder.encode(contents)

		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Self.remove(temporaryURL)
		do {
			try prepare(data)
			guard rename(temporaryURL.path, url.path) == 0 else { throw Self.lastError() }
		} catch {
			try? Self.remove(temporaryURL)
			throw error
		}
	}

	/// Deletes the file and a write that was cut short.
	func delete() throws {
		let removals = [url, temporaryURL].map { file in Result { try Self.remove(file) } }
		for removal in removals {
			try removal.get()
		}
	}

	/// Writes beside the file, private from the moment it exists, and never
	/// into a file or a link that was already there.
	private func prepare(_ data: Data) throws {
		var temporaryURL = temporaryURL
		let descriptor = open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
		guard descriptor >= 0 else { throw Self.lastError() }
		let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		defer { try? handle.close() }
		try handle.write(contentsOf: data)
		try handle.synchronize()

		/* It moves into place already excluded. */
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try temporaryURL.setResourceValues(values)
	}

	/// Removes a file, a link itself rather than what it leads to, or an empty
	/// folder in its place.
	private static func remove(_ file: URL) throws {
		guard Darwin.remove(file.path) != 0, errno != ENOENT else { return }
		throw lastError()
	}

	private static func lastError() -> POSIXError {
		POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
	}
}
