// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated struct FileLogDestination: Sendable, Equatable {
	nonisolated enum Folder: Sendable, Equatable {
		case bookmark(Data)
		case directory(URL)
	}

	let folder: Folder
	let relativePath: String
}

nonisolated enum FileLogOperation: Sendable, Equatable {
	case write(UUID, FileLogDestination, Date, String)
	case reopen(UUID, FileLogDestination?, Date)
	case close(UUID)
	case sweep(Date)
	case flush
	case shutdown

	/// The logger whose file this touches, or `nil` for one about every file.
	var loggerIdentifier: UUID? {
		switch self {
		case let .write(identifier, _, _, _), let .reopen(identifier, _, _), let .close(identifier): identifier
		case .sweep, .flush, .shutdown: nil
		}
	}
}

/// Why a transcript could not be written.
nonisolated enum FileLogFailure: Sendable, Equatable {
	case outOfSpace
	/// The folder or a file in it cannot be reached, created, opened or written.
	case folderUnavailable

	init(_ error: any Error) {
		var current: NSError? = error as NSError
		// Bound traversal even if a malformed underlying-error chain contains a cycle.
		for _ in 0 ..< 16 {
			guard let candidate = current else { break }
			if (candidate.domain == NSPOSIXErrorDomain && candidate.code == Int(ENOSPC)) ||
				(candidate.domain == NSCocoaErrorDomain && candidate.code == CocoaError.fileWriteOutOfSpace.rawValue)
			{
				self = .outOfSpace
				return
			}
			current = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
		}
		self = .folderUnavailable
	}
}

/// What became of one operation.
nonisolated struct FileLogResult: Sendable, Equatable {
	private(set) var failure: FileLogFailure?

	var succeeded: Bool {
		failure == nil
	}

	init(failure: FileLogFailure? = nil) {
		self.failure = failure
	}

	/// Closing after a failed write can fail too; a full disk is the reason worth
	/// keeping, and otherwise the first one is.
	mutating func record(_ error: any Error) {
		let next = FileLogFailure(error)
		if failure == nil || next == .outOfSpace {
			failure = next
		}
	}
}
