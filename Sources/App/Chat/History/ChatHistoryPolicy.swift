// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

enum ChatHistoryPolicy {
	static let defaultRequestLimit: UInt = 100
	static let readMarkerDebounceInterval: TimeInterval = 1
	/// How many scroll-back pages may be waited for at once.
	static let maximumPendingRequests = 64
	static let requestTimeout: TimeInterval = 30
	/// Begins the label of every history request, so that a reply nothing waits
	/// for any more is still recognized as history.
	static let requestLabelPrefix = "history-"
	/// How many pages a catch-up or a gap fill asks for before it stops.
	static let maximumPagingPages = 10

	static func canUseServerHistory(
		isLoggedIn: Bool,
		capabilityEnabled: Bool,
		isConsole: Bool,
		isDirectChat: Bool,
		isZNCDirectConversation: Bool,
		targetFailed: Bool
	) -> Bool {
		isLoggedIn && capabilityEnabled && !isConsole && !isDirectChat && !isZNCDirectConversation && !targetFailed
	}

	static func shouldAdvanceMarker(candidate: Date, previous: Date?) -> Bool {
		previous == nil || candidate > previous ?? .distantFuture
	}
}
