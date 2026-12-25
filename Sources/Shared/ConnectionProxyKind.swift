// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// Raw values are persisted. Values 4 and 7 are retired and must not be reused.
nonisolated enum ConnectionProxyKind: UInt, Codable, Sendable {
	case none = 0
	case automatic = 1
	case socks5 = 5
	case HTTP = 6
	case tor = 8
}
