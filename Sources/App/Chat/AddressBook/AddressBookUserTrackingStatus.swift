// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Where a watched person stands, as the last WATCH, MONITOR or ISON answer
 left them. */
enum AddressBookUserTrackingStatus: Sendable {
	case unknown
	case signedOff
	case signedOn
	case available
	case notAvailable
	case away
	case notAway
}
