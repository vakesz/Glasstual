// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Darwin
import Foundation
import os

/// Owns all transcript handles, bookmark resolution and security-scope leases.
/// Only the FIFO consumer calls process; file operations do not suspend.
actor FileLogSink {
	private struct OpenFile: Sendable {
		let handle: FileHandle
		let scope: URL?
		let destination: FileLogDestination
		let day: Date
		/// When the file was opened or last written to, which is what the idle sweep reads.
		var lastUse: Date
	}

	private let logger = Logger(subsystem: LogSubsystem.current, category: "FileLogSink")
	private var files: [UUID: OpenFile] = [:]
	/// Built once; each write only refreshes its time zone, so a change of the
	/// system's zone still decides which day a line belongs to.
	private var calendar = Calendar(identifier: .gregorian)

	isolated deinit {
		var result = FileLogResult()
		for identifier in Array(files.keys) {
			close(identifier, result: &result)
		}
	}

	func process(_ operation: FileLogOperation) -> FileLogResult {
		var result = FileLogResult()
		switch operation {
		case let .write(identifier, destination, date, string):
			do {
				try open(identifier, destination: destination, at: date, result: &result)
				try files[identifier]?.handle.write(contentsOf: Data((string + "\n").utf8))
				files[identifier]?.lastUse = date
			} catch {
				record(error, result: &result)
				close(identifier, result: &result)
			}
		case let .reopen(identifier, destination, date):
			guard let destination else { close(identifier, result: &result); return result }
			do { try open(identifier, destination: destination, at: date, result: &result) } catch {
				record(error, result: &result)
			}
		case let .close(identifier):
			close(identifier, result: &result)
		case let .sweep(date):
			for identifier in Array(files.keys) {
				if let lastUse = files[identifier]?.lastUse, date.timeIntervalSince(lastUse) > 1200 {
					close(identifier, result: &result)
				}
			}
		case .flush:
			for identifier in Array(files.keys) {
				do { try files[identifier]?.handle.synchronize() } catch {
					record(error, result: &result)
					close(identifier, result: &result)
				}
			}
		case .shutdown:
			for identifier in Array(files.keys) {
				close(identifier, result: &result)
			}
		}
		return result
	}

	private func open(
		_ identifier: UUID, destination: FileLogDestination, at date: Date, result: inout FileLogResult
	) throws {
		calendar.timeZone = .current
		let day = calendar.startOfDay(for: date)
		if let file = files[identifier], file.destination == destination, file.day == day {
			return
		}
		close(identifier, result: &result)

		let root: URL
		var scope: URL?
		switch destination.folder {
		case let .bookmark(bookmark):
			var stale = false
			root = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
			               relativeTo: nil, bookmarkDataIsStale: &stale)
			guard root.startAccessingSecurityScopedResource() else {
				throw CocoaError(.fileWriteNoPermission)
			}
			scope = root
		case let .directory(directory):
			root = directory
		}
		do {
			let directory = root.appendingPathComponent(destination.relativePath, isDirectory: true)
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			let url = directory.appendingPathComponent(TranscriptDay(date, in: calendar).filename)
			// O_CREAT without O_TRUNC preserves existing logs, including another logger's writes.
			let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, S_IRUSR | S_IWUSR)
			guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
			let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
			files[identifier] = OpenFile(
				handle: handle,
				scope: scope,
				destination: destination,
				day: day,
				lastUse: date
			)
		} catch {
			scope?.stopAccessingSecurityScopedResource()
			throw error
		}
	}

	private func close(_ identifier: UUID, result: inout FileLogResult) {
		guard let file = files.removeValue(forKey: identifier) else { return }
		do { try file.handle.synchronize() } catch { record(error, result: &result) }
		do { try file.handle.close() } catch { record(error, result: &result) }
		file.scope?.stopAccessingSecurityScopedResource()
	}

	private func record(_ error: Error, result: inout FileLogResult) {
		let failure = error as NSError
		logger.error(
			"Transcript file operation failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public): \(failure.localizedDescription, privacy: .private)"
		)
		result.record(error)
	}
}
