// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// Controls which IP address families Network.framework may use. Raw values
/// are persisted.
nonisolated enum ConnectionAddressKind: UInt, Codable, Sendable {
	case `default` = 0
	case v4 = 1
	case v6 = 2
}
