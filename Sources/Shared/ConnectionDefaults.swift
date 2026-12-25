// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

nonisolated enum ConnectionDefaults {
	static let serverPort: UInt16 = 6667
	static let serverPortSecure: UInt16 = 6697
	static let webSocketPort: UInt16 = 80
	static let webSocketPortSecure: UInt16 = 443
	static let proxyPort: UInt16 = 1080
	static let floodControlDelayInterval: UInt = 2
	static let floodControlMaximumMessages: UInt = 6
	/// What either flood-control value may be: seconds, or lines.
	static let floodControlRange: ClosedRange<UInt> = 1 ... 60
}
