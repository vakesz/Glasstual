// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Date formatting")
struct DateFormattingTests {
	/** The one ISO 8601 spelling the protocol layer writes: UTC, to the
	 millisecond, with the fraction always present.

	 It used to be one mutable `DateFormatter` the whole process reached for, so
	 anything that set `dateFormat` on it changed how every other timestamp
	 parsed; two callers cannot reach each other through a value. */
	@Test("The ISO spelling is UTC to the millisecond")
	func formatterWritesUTCMilliseconds() {
		#expect(DateFormatting.iso8601String(from: Date(timeIntervalSince1970: 1_700_000_000.5))
			== "2023-11-14T22:13:20.500Z")
		#expect(DateFormatting.iso8601String(from: Date(timeIntervalSince1970: 1_700_000_000))
			== "2023-11-14T22:13:20.000Z")
	}

	/** A millisecond figure is rarely exact in binary — the nearest `Double` to
	 `.123` sits just below it — and `Date.ISO8601FormatStyle` truncates the
	 fraction where the `DateFormatter` it replaced rounded it. Every MARKREAD,
	 CHATHISTORY and CTCP TIME stamp went out a millisecond early. */
	@Test("A fractional second is rounded rather than truncated")
	func fractionalSecondsAreRounded() {
		#expect(DateFormatting.iso8601String(from: Date(timeIntervalSince1970: 1_700_000_000.123))
			== "2023-11-14T22:13:20.123Z")
		#expect(DateFormatting.iso8601String(from: Date(timeIntervalSince1970: 1_700_000_000.001))
			== "2023-11-14T22:13:20.001Z")
		/* Rounding up through the second is still the right moment, and the
		 whole stamp moves with it. */
		#expect(DateFormatting.iso8601String(from: Date(timeIntervalSince1970: 1_700_000_000.9999))
			== "2023-11-14T22:13:21.000Z")
	}

	@Test("The ISO representation round-trips, and only that representation parses")
	func formatterRoundTripsUTC() throws {
		let moment = Date(timeIntervalSince1970: 1_700_000_000.123)

		let text = DateFormatting.iso8601String(from: moment)
		let parsed = try #require(DateFormatting.date(fromISO8601: text))

		#expect(abs(parsed.timeIntervalSince(moment)) < 0.001)
		#expect(text.hasSuffix("Z"))
		#expect(DateFormatting.date(fromISO8601: "14 November 2023") == nil)
		#expect(DateFormatting.date(fromISO8601: "") == nil)
	}

	/** A transcript row carries a date read back off disk, and one that is not a
	 moment `localtime_r` can name would trap on the narrowing to `time_t`.
	 An unformattable stamp reads as no stamp, which is what callers expect. */
	@Test(
		"A stored date that is not a moment formats as nothing rather than trapping",
		arguments: [Double.nan, .infinity, -.infinity, 1e300, -1e300] as [TimeInterval]
	)
	func storedDatesThatAreNotMomentsFormatAsNothing(_ seconds: TimeInterval) {
		let date = Date(timeIntervalSince1970: seconds)

		#expect(DateFormatting.timestamp(date, format: "[%H:%M:%S]") == nil)
	}

	@Test("A stored date that is a moment still formats")
	func storedDatesThatAreMomentsStillFormat() throws {
		let date = Date(timeIntervalSince1970: 1_709_641_800)
		let formatted = try #require(DateFormatting.timestamp(date, format: "[%H:%M:%S]"))

		#expect(formatted.hasPrefix("["))
		#expect(formatted.hasSuffix("]"))
	}

	// MARK: - The reader's short time

	/// 14:05:09 UTC on 5 March 2024.
	private static let afternoon = Date(timeIntervalSince1970: 1_709_647_509)

	@Test("The time token is hours and minutes on the locale's 24-hour clock")
	func timeTokenUsesTwentyFourHourLocale() throws {
		let formatted = try #require(DateFormatting.timestamp(
			Self.afternoon,
			format: DateFormatting.localizedTimeToken,
			locale: Locale(identifier: "en_GB"),
			timeZone: .gmt
		))

		#expect(formatted == "14:05")
	}

	@Test("The time token follows a 12-hour locale")
	func timeTokenUsesTwelveHourLocale() throws {
		let formatted = try #require(DateFormatting.timestamp(
			Self.afternoon,
			format: DateFormatting.localizedTimeToken,
			locale: Locale(identifier: "en_US"),
			timeZone: .gmt
		))

		#expect(formatted.hasPrefix("2:05"))
		#expect(formatted.hasSuffix("PM"))
	}

	@Test("The time token composes with strftime text around it")
	func timeTokenComposes() throws {
		let formatted = try #require(DateFormatting.timestamp(
			Self.afternoon,
			format: "[\(DateFormatting.localizedTimeToken)] %%",
			locale: Locale(identifier: "en_GB"),
			timeZone: .gmt
		))

		#expect(formatted == "[14:05] %")
	}

	@Test("A strftime pattern without the token is unchanged")
	func strftimePatternIsUnchanged() throws {
		let date = Date(timeIntervalSince1970: 1_709_641_800)
		let formatted = try #require(DateFormatting.timestamp(date, format: "%H:%M:%S"))

		#expect(formatted.count == 8)
		#expect(formatted.filter { $0 == ":" }.count == 2)
	}
}
