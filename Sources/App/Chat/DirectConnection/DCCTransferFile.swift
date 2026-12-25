// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation

/** The file a transfer reads from, or the one it writes into.

 The descriptor, not a path, is the authority for transfer I/O. A download is
 written under a staged name, the wanted one followed by `.part`, and takes the
 wanted name in ``finish()``, so an unfinished file never looks like a whole
 one. */
actor DCCTransferFile {
	/// Where the file was opened. For a download that is its staged name.
	nonisolated let path: String
	nonisolated let initialSize: UInt64
	nonisolated let accessURL: URL
	private let handle: FileHandle
	private let device: dev_t
	private let inode: ino_t
	private let writable: Bool
	/// The name a download takes once it is complete.
	private let wanted: URL
	/// Where the file is now.
	private var currentPath: String
	private var accessLease: FileTransferAccessLease?
	private var closed = false

	init(
		url: URL,
		receiving: Bool,
		accessURL: URL? = nil,
		startAccess: @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
		stopAccess: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
	) throws {
		let lease = FileTransferAccessLease(url: accessURL ?? url, startAccess: startAccess, stopAccess: stopAccess)
		let reservation = try Self.reserve(url: url, receiving: receiving)

		self.accessURL = lease.url
		handle = FileHandle(fileDescriptor: reservation.descriptor, closeOnDealloc: true)
		path = reservation.path
		initialSize = reservation.size
		device = reservation.device
		inode = reservation.inode
		writable = receiving
		wanted = url
		currentPath = reservation.path
		accessLease = lease
	}

	/// Reserves the descriptor away from the caller's actor.
	@concurrent
	static func open(url: URL, receiving: Bool, accessURL: URL? = nil) async throws -> DCCTransferFile {
		try Task.checkCancellation()
		let file = try DCCTransferFile(url: url, receiving: receiving, accessURL: accessURL)
		if Task.isCancelled {
			await file.close()
			throw CancellationError()
		}
		return file
	}

	/// The descriptor a transfer owns, and what it was opened on.
	private struct Reservation {
		let descriptor: Int32
		let path: String
		let size: UInt64
		let device: dev_t
		let inode: ino_t
	}

	/// The end of a staged download's name.
	static let stagedSuffix = ".part"

	/** `url`, or its `number`th alternative, with `suffix` at the end.

	 The stem is trimmed so that the whole name still fits a filename. */
	private static func alternative(_ number: Int, to url: URL, suffix: String = "") -> URL {
		let ext = url.pathExtension.utf8.count <= 200 ? url.pathExtension : ""
		var stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
		let ending = (number == 0 ? "" : "_\(number)") + (ext.isEmpty ? "" : ".\(ext)") + suffix
		while stem.utf8.count + ending.utf8.count > Int(NAME_MAX), !stem.isEmpty {
			stem.removeLast()
		}
		return url.deletingLastPathComponent().appendingPathComponent(stem + ending)
	}

	/// Opens the file this transfer owns, once and exclusively.
	///
	/// A receiver never writes over a file that is already there: `O_EXCL`
	/// refuses the name and the reservation takes the next free one.
	private static func reserve(url: URL, receiving: Bool) throws -> Reservation {
		var candidate = url
		var number = 0
		var descriptor: Int32

		repeat {
			try Task.checkCancellation()
			if receiving {
				candidate = alternative(number, to: url, suffix: stagedSuffix)
				descriptor = createExclusively(at: candidate)
			} else {
				descriptor = Darwin.open(candidate.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
			}
			if descriptor >= 0 {
				break
			}
			guard receiving, errno == EEXIST else {
				throw receiving ? DCCTransferError.fileUnwritable : .fileUnreadable
			}
			number += 1
		} while true

		var info = stat()

		guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
			Darwin.close(descriptor)
			throw receiving ? DCCTransferError.fileUnwritable : .fileUnreadable
		}

		return Reservation(
			descriptor: descriptor,
			path: candidate.path,
			size: UInt64(info.st_size),
			device: info.st_dev,
			inode: info.st_ino
		)
	}

	private static func createExclusively(at url: URL) -> Int32 {
		Darwin.open(url.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
	}

	deinit {
		try? handle.close()
	}

	/** Gives a complete download the name it was sent under, or the next free
	 one, and answers with its path.

	 It never replaces a file. When it fails the bytes stay under the staged
	 name. */
	func finish() throws -> String {
		guard writable else { throw DCCTransferError.fileUnwritable }
		_ = try size()
		guard currentPath == path else { return currentPath }

		var number = 0
		while true {
			let target = Self.alternative(number, to: wanted)
			if try move(to: target) {
				currentPath = target.path
				return currentPath
			}
			number += 1
		}
	}

	/// Renames the file to `target`, or answers `false` when that name is taken.
	private func move(to target: URL) throws -> Bool {
		if renamex_np(currentPath, target.path, UInt32(RENAME_EXCL)) == 0 {
			return true
		}
		switch errno {
		case EEXIST:
			return false
		case ENOTSUP, EINVAL:
			/* The volume cannot refuse to replace a file, so the name is taken
			 with an empty one first and only that one is replaced. */
			let reservation = Self.createExclusively(at: target)
			guard reservation >= 0 else {
				if errno == EEXIST {
					return false
				}
				throw DCCTransferError.fileUnwritable
			}
			Darwin.close(reservation)
			guard rename(currentPath, target.path) == 0 else { throw DCCTransferError.fileUnwritable }
			return true
		default:
			throw DCCTransferError.fileUnwritable
		}
	}

	/// Empties a download that starts over.
	func truncate() throws {
		guard writable, try size() > 0 else { return }
		guard ftruncate(handle.fileDescriptor, 0) == 0 else { throw DCCTransferError.fileUnwritable }
	}

	/// The file's size, provided that it is still where it was put.
	func size() throws -> UInt64 {
		var info = stat()
		var named = stat()
		guard !closed, fstat(handle.fileDescriptor, &info) == 0,
		      lstat(currentPath, &named) == 0, named.st_dev == device, named.st_ino == inode,
		      named.st_mode & S_IFMT == S_IFREG, info.st_size >= 0
		else { throw writable ? DCCTransferError.fileUnwritable : .fileUnreadable }
		return UInt64(info.st_size)
	}

	func read(at offset: UInt64, count: Int) throws -> Data {
		try Task.checkCancellation()
		guard !closed, !writable else { throw DCCTransferError.fileUnreadable }
		do {
			try handle.seek(toOffset: offset)
			guard let data = try handle.read(upToCount: count), !data.isEmpty else {
				throw DCCTransferError.fileUnreadable
			}
			return data
		} catch { throw DCCTransferError.fileUnreadable }
	}

	func write(_ data: Data, at offset: UInt64) throws {
		try Task.checkCancellation()
		guard !closed, writable else { throw DCCTransferError.fileUnwritable }
		do {
			try handle.seek(toOffset: offset)
			try handle.write(contentsOf: data)
		} catch {
			let error = error as NSError
			if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) {
				throw DCCTransferError.storageFull
			}
			throw DCCTransferError.fileUnwritable
		}
	}

	func close() {
		guard !closed else { return }
		closed = true
		try? handle.close()
		accessLease = nil
		// Keep partials and empty reservations. A path identity check followed by
		// unlink is not atomic, so it cannot safely authorize deletion here.
	}
}
