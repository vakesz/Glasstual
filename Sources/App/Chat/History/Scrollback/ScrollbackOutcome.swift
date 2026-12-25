// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreData
import Foundation

/* How the store answers each thing it can be asked to do. One file so the five
 answers stay comparable: each of them distinguishes a database that is not
 there from a database that refused the work. */

/// Whether the database this process writes to could be opened.
nonisolated enum ScrollbackOpenOutcome: Sendable {
	case opened
	/// `isUnreadable` when the file itself is what is wrong, so that trying
	/// again cannot help. A full disk, a lock or a permission is not that.
	case failed(reason: String?, isUnreadable: Bool = false)

	static func failed(_ error: any Error) -> Self {
		.failed(reason: error.localizedDescription, isUnreadable: isUnreadable(error as NSError))
	}

	private static func isUnreadable(_ error: NSError) -> Bool {
		if error.domain == NSCocoaErrorDomain {
			let codes: [CocoaError.Code] = [
				.persistentStoreInvalidType, .persistentStoreIncompatibleSchema,
				.persistentStoreIncompatibleVersionHash, .fileReadCorruptFile,
			]
			if codes.contains(CocoaError.Code(rawValue: error.code)) {
				return true
			}
		}
		if let code = error.domain == NSSQLiteErrorDomain ? error.code : error.userInfo[NSSQLiteErrorDomain] as? Int {
			// SQLITE_CORRUPT and SQLITE_NOTADB, below any extended code.
			return [11, 26].contains(code & 0xFF)
		}
		return error.underlyingErrors.contains { isUnreadable($0 as NSError) }
	}

	var isUnreadable: Bool {
		if case .failed(_, isUnreadable: true) = self {
			true
		} else {
			false
		}
	}

	var isOpen: Bool {
		if case .opened = self {
			true
		} else {
			false
		}
	}
}

/// Whether an unreadable database was moved out of the way.
nonisolated enum ScrollbackSetAsideOutcome: Equatable, Sendable {
	case moved
	/// The database is open, or it is not the file that is wrong.
	case unavailable
	case failed(String)
}

nonisolated enum ScrollbackFetchOutcome: Sendable {
	/// Only a successful empty page proves exhaustion at the requested cursor.
	case page([ScrollbackEntry])
	case failed(ScrollbackFetchFailure)
	case cancelled
}

nonisolated enum ScrollbackSaveOutcome: Equatable, Sendable {
	case saved
	case failed(String)
}

nonisolated enum ScrollbackWriteOutcome: Equatable, Sendable {
	case accepted
	case unavailable
	case failed(String)
}

nonisolated enum ScrollbackDeletionOutcome: Sendable {
	case deleted(ScrollbackQueries.DeletionResult)
	case unavailable
	case failed(String)
}

/// Replacing an acknowledged line must never recreate a cleared or pruned row.
nonisolated enum ScrollbackReplacementOutcome: Equatable, Sendable {
	case replaced
	case missing
	case unavailable
	case failed(String)
}

/** Redacting a stored line must never recreate a cleared or pruned row.

 `redacted` carries the line as it is stored now, so the duplicate index can be
 told what the row holds instead of the text it held. */
nonisolated enum ScrollbackRedactionOutcome: Equatable, Sendable {
	case redacted(ChatLine)
	case missing
	case unavailable
	case failed(String)
}

/// What a search over stored history answers. Matches arrive newest first and
/// capped; `truncated` says there were more than the cap.
nonisolated enum ScrollbackSearchOutcome: Equatable, Sendable {
	case results([ScrollbackSearchHit], truncated: Bool)
	case unavailable
	case failed(String)
	case cancelled
}
