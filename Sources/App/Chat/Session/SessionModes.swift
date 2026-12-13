// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

enum SessionConnectMode: UInt, Sendable {
	case normal
	case retry
	case reconnect
}

enum SessionDisconnectMode: UInt, Sendable {
	case normal
	case computerSleep
	case badCertificate
	case reachabilityChange
	case serverRedirect

	/// What the console says the connection ended for.
	var reasonText: String {
		switch self {
		case .normal: String(localized: .IRC.miscellaneousMessagesRelatedDisconnected)
		case .computerSleep: String(localized: .IRC.disconnectedForSleepMode)
		case .badCertificate: String(localized: .IRC.disconnectedFromServerBecause)
		case .serverRedirect: String(localized: .IRC.disconnectedForServerRedirect)
		case .reachabilityChange: String(localized: .IRC.disconnectedFromServerBecauseTheInternet)
		@unknown default: String(localized: .IRC.miscellaneousMessagesRelatedDisconnected)
		}
	}
}
