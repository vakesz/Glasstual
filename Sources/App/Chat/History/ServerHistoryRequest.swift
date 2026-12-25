// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One page of scroll-back, as the transcript asks for it.

 A `CHATHISTORY BEFORE` is the only request whose answer a view waits on, so
 these values and the callback they travel with are what the chat layer and
 the transcript agree on. */
struct ServerHistoryRequest: Equatable {
	let id: UUID
	let before: Date
	let oldestLineNumber: String?
	let messageIdentifier: String?
	/// How many lines to ask for, or `nil` for a page of the usual size.
	let limit: UInt?

	init(
		id: UUID,
		before: Date,
		oldestLineNumber: String?,
		messageIdentifier: String? = nil,
		limit: UInt? = nil
	) {
		self.limit = limit
		self.id = id
		self.before = before
		self.oldestLineNumber = oldestLineNumber
		self.messageIdentifier = messageIdentifier
	}
}

/// Whether the server has more to give before this page.
enum ServerHistoryPageExtent {
	case unknown
	/// The server answered with nothing, or said there is nothing before this.
	case exhausted
}
