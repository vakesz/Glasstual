// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Dialling refuses what no connection could be made to.
struct DCCConnectionEndpointTests {
	@Test("An empty host is a bad parameter, not a connection attempt")
	func emptyHost() async {
		await #expect(throws: DCCTransferError.badParameter) {
			try await DCCConnectionEndpoint.connect(toHost: "", port: 5000, interfaceName: nil, timeout: .seconds(1))
		}
	}

	@Test("An interface that is not there is reported rather than dialled around")
	func unknownInterface() async {
		await #expect(throws: DCCTransferError.interfaceUnavailable("absent0")) {
			try await DCCConnectionEndpoint.connect(
				toHost: "127.0.0.1", port: 5000, interfaceName: "absent0", timeout: .seconds(1)
			)
		}
	}

	@Test("An interface that is up has an address to dial from, and this Mac's own is not offered as a choice")
	func knownInterface() throws {
		#expect(try DCCTransport.localEndpoint(interfaceName: "lo0") != nil)
		#expect(try DCCTransport.localEndpoint(interfaceName: "") == nil)
		#expect(DCCTransport.interfaceNames().contains("lo0") == false)
	}
}
