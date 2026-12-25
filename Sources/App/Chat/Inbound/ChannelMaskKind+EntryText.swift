// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ChannelMaskKind {
	/// One list entry as the console prints it. A server that answers without
	/// a setter and a date says only that the mask is on the list.
	func entryText(channelName: String, mask: String, setBy: String?, date: String?) -> String {
		if let setBy, let date {
			switch self {
			case .ban: String(localized: .IRC.banInSet(channelName, mask, setBy, date))
			case .inviteException: String(localized: .IRC.inviteExceptionInSet(channelName, mask, setBy, date))
			case .banException: String(localized: .IRC.banExceptionInSet(channelName, mask, setBy, date))
			case .quiet: String(localized: .IRC.quietInSet(channelName, mask, setBy, date))
			}
		} else {
			switch self {
			case .ban: String(localized: .IRC.banList(channelName, mask))
			case .inviteException: String(localized: .IRC.inviteException(channelName, mask))
			case .banException: String(localized: .IRC.banException(channelName, mask))
			case .quiet: String(localized: .IRC.quietList(channelName, mask))
			}
		}
	}
}
