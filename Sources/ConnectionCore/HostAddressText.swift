// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Network

/// A connected endpoint's host as it is shown to the user.
public nonisolated enum HostAddressText {
	/// The name or address of `host`. The interface zone Network.framework
	/// writes after a scoped address says nothing about the server, so it is
	/// left off.
	public static func text(for host: NWEndpoint.Host) -> String? {
		switch host {
		case let .name(name, _): name
		case let .ipv4(address): withoutZone("\(address)")
		case let .ipv6(address): withoutZone("\(address)")
		@unknown default: nil
		}
	}

	private static func withoutZone(_ address: String) -> String {
		String(address.prefix { $0 != "%" })
	}
}
