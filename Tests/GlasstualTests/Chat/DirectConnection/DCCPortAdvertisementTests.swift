// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("DCC port advertisement")
struct DCCPortAdvertisementTests {
	private typealias Mapping = DCCPortAdvertisement.Mapping

	@Test("A port the router made public is offered with the router's address")
	func publicMapping() {
		let mapping = Mapping(error: 0, isMapped: true, publicPort: 6000, publicAddress: "93.184.216.34")
		let offered = DCCPortAdvertisement.offered(for: mapping, listeningOn: 5000)

		#expect(offered.port == 6000)
		#expect(offered.routerAddress == "93.184.216.34")
	}

	@Test("A mapping the internet cannot reach is not offered", arguments: [
		Mapping(error: 0, isMapped: true, publicPort: 6000, publicAddress: "192.168.0.2"),
		Mapping(error: 0, isMapped: true, publicPort: 6000, publicAddress: "100.64.7.1"),
		Mapping(error: 0, isMapped: true, publicPort: 6000, publicAddress: "0.0.0.0"),
		Mapping(error: 0, isMapped: true, publicPort: 6000, publicAddress: nil),
		Mapping(error: 0, isMapped: true, publicPort: 0, publicAddress: "93.184.216.34"),
		Mapping(error: 0, isMapped: false, publicPort: 6000, publicAddress: "93.184.216.34"),
		Mapping(error: -65564, isMapped: true, publicPort: 6000, publicAddress: "93.184.216.34"),
	])
	func unreachableMapping(mapping: DCCPortAdvertisement.Mapping) {
		let offered = DCCPortAdvertisement.offered(for: mapping, listeningOn: 5000)

		#expect(offered.port == 5000)
		#expect(offered.routerAddress == nil)
	}
}
