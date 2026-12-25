// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The SOCKS listener of a Tor that runs on this Mac.

 The connection host dials a Tor session through it, and the application
 fetches that session's images through it, so both ask here where it is. */
public nonisolated enum TorListener {
	public static let address = "127.0.0.1"
	/// Tor Browser's port, then the one a Tor service of its own listens on.
	public static let ports: [UInt16] = [9150, 9050]

	/// The port Tor accepts connections on now, or nil when none is running.
	public static func acceptingPort() async -> UInt16? {
		await LoopbackPortProbe.firstAcceptingPort(among: ports)
	}
}
