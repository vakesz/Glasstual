// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession: PresenceHost, WhoPollingHost {
	var addressBookEntries: [AddressBookEntry] {
		config.ignoreList
	}

	var sendsWhoRequestsToChannels: Bool {
		config.sendWhoCommandRequestsToChannels
	}

	func notifyTrackedPresence(of nickname: String, text: String) {
		notifyEvent(
			.addressBookMatch,
			lineType: .notice,
			target: nil,
			nickname: nickname,
			text: text
		)
	}
}
