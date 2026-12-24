// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** An entry in a session's in-memory highlight log.

 A value, owned by the session that logged it (`ServerSession.cachedHighlights`) and
 read by `HighlightLogWindow`, which sorts and draws the entries itself
 rather than binding an `NSArrayController` to them by KVC key path.

 Its identity is the line it logged: `lineNumber` names one printed line. */
struct HighlightRecord: Codable, Hashable, Sendable {
	var lineLogged: ChatLine
	var sessionId: String
	var conversationId: String

	var timeLogged: Date {
		lineLogged.receivedAt
	}

	var lineNumber: String {
		lineLogged.uniqueIdentifier
	}
}
