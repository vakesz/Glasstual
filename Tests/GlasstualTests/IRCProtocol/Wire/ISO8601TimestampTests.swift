// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("ISO 8601 timestamps")
struct ISO8601TimestampTests {
	/** The one ISO 8601 spelling the protocol layer writes: UTC, to the
	 millisecond, with the fraction always present. */
	@Test("The ISO spelling is UTC to the millisecond")
	func writesUTCMilliseconds() {
		#expect(ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_700_000_000.5))
			== "2023-11-14T22:13:20.500Z")
		#expect(ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_700_000_000))
			== "2023-11-14T22:13:20.000Z")
	}

	/** A millisecond figure is rarely exact in binary — the nearest `Double` to
	 `.123` sits just below it — so a truncated fraction would send every
	 MARKREAD, CHATHISTORY and CTCP TIME stamp a millisecond early. */
	@Test("A fractional second is rounded rather than truncated")
	func fractionalSecondsAreRounded() {
		#expect(ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_700_000_000.123))
			== "2023-11-14T22:13:20.123Z")
		#expect(ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_700_000_000.001))
			== "2023-11-14T22:13:20.001Z")
		/* Rounding up through the second is still the right moment, and the
		 whole stamp moves with it. */
		#expect(ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_700_000_000.9999))
			== "2023-11-14T22:13:21.000Z")
	}

	@Test("The ISO representation round-trips, and only that representation parses")
	func roundTripsUTC() throws {
		let moment = Date(timeIntervalSince1970: 1_700_000_000.123)

		let text = ISO8601Timestamp.string(from: moment)
		let parsed = try #require(ISO8601Timestamp.date(from: text))

		#expect(abs(parsed.timeIntervalSince(moment)) < 0.001)
		#expect(text.hasSuffix("Z"))
		#expect(ISO8601Timestamp.date(from: "14 November 2023") == nil)
		#expect(ISO8601Timestamp.date(from: "") == nil)
	}
}
