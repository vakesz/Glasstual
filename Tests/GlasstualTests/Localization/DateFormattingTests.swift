// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Date formatting")
struct DateFormattingTests {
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

	@Test("A moment ahead names its day only when that is not today")
	func upcomingMoments() throws {
		let calendar = Calendar.current
		let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9)))
		let evening = try #require(calendar.date(byAdding: .hour, value: 11, to: morning))
		let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: evening))

		let today = DateFormatting.upcoming(evening, relativeTo: morning)
		let tomorrow = DateFormatting.upcoming(nextDay, relativeTo: morning)

		#expect(today == evening.formatted(date: .omitted, time: .shortened))
		#expect(tomorrow == nextDay.formatted(date: .abbreviated, time: .shortened))
	}
}
