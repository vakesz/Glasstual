// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The chat history a session has asked for and is still waiting on.

 The private state of ``ChatHistoryRequests``. A `CHATHISTORY` reply arrives as
 a batch some time after the request, so what the session is waiting for
 outlives the call that asked. */
struct ChatHistorySession {
	var requests = ChatHistoryRequestRegistry()
	/// Casefolded targets whose history request the server refused.
	var failedTargets: Set<String> = []
	/// Set once the server answered a message identifier with
	/// `INVALID_MSGREFTYPE`: pages are asked for by time from then on.
	var refusesMessageIdentifiers = false
	/// Messages known to be missing, keyed by conversation identity. They
	/// outlive the connection: the next catch-up starts from the newest line
	/// known, which is past them.
	var gaps: [String: ChatHistoryGap] = [:]
	/// Set once the server refused `TARGETS`; it is not asked again on this connection.
	var refusesTargets = false
}
