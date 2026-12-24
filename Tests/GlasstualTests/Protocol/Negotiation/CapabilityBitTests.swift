// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The SASL and ZNC capability bits were anonymous `1 << n` literals built at
/// the point of use. Naming them only helps if the numbers did not move.
struct CapabilityBitTests {
	@Test(arguments: [
		(CapabilitySet.saslGeneric, UInt(1) << 22),
		(.zncServerTime, UInt(1) << 25),
		(.zncServerTimeISO, UInt(1) << 26),
		(.zncPlaybackModule, UInt(1) << 27),
	])
	func keepsThePinnedBitPositions(testCase: (CapabilitySet, UInt)) {
		#expect(testCase.0.rawValue == testCase.1)
	}

	@Test
	func doesNotCollideWithTheNeighbouringNamedBits() {
		let named: [CapabilitySet] = [
			.labeledResponse, .saslGeneric, .zncServerTime, .zncServerTimeISO,
			.zncPlaybackModule, .accountNotify,
		]

		#expect(Set(named.map(\.rawValue)).count == named.count)
	}
}
