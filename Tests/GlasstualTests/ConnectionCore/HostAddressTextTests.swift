// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Network
import Testing

@Suite("Host address text")
nonisolated struct HostAddressTextTests {
	@Test(
		"An address reads as it is written, without an interface zone",
		arguments: [
			("127.0.0.1", "127.0.0.1"),
			("::1", "::1"),
			("2001:db8::1", "2001:db8::1"),
			("fe80::1%lo0", "fe80::1"),
			("irc.example.net", "irc.example.net"),
		]
	)
	func text(host: String, expected: String) {
		#expect(HostAddressText.text(for: NWEndpoint.Host(host)) == expected)
	}
}
