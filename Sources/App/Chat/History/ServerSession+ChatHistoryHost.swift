// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession: ChatHistoryRequestHost {
	var connectionIdentifier: String? {
		socket?.uniqueIdentifier
	}
}

extension ServerSession: ChatHistoryHost {
	var newestSeenServerTime: TimeInterval {
		config.lastMessageServerTime
	}
}
