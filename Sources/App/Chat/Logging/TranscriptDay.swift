// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The day a transcript file holds, from its `YYYY-MM-DD.txt` name.

 Calendar numbers rather than a `Date`: the writer chose the day in the time
 zone it was written in, and the name is the only record of which. */
nonisolated struct TranscriptDay: Hashable, Comparable, Sendable {
	let year: Int
	let month: Int
	let day: Int

	init(year: Int, month: Int, day: Int) {
		self.year = year
		self.month = month
		self.day = day
	}

	/// The day `date` falls on in `calendar`, in the calendar's time zone.
	init(_ date: Date, in calendar: Calendar) {
		self.init(
			year: calendar.component(.year, from: date),
			month: calendar.component(.month, from: date),
			day: calendar.component(.day, from: date)
		)
	}

	/// `nil` for a file that is not a day's transcript.
	init?(filename: String) {
		let stem = filename.hasSuffix(".txt") ? String(filename.dropLast(4)) : ""
		let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
		guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
		      let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
		      (1 ... 12).contains(month), (1 ... 31).contains(day)
		else { return nil }

		self.init(year: year, month: month, day: day)
	}

	/// The file name the writer gives this day.
	var filename: String {
		String(format: "%04d-%02d-%02d.txt", year, month, day)
	}

	/// The day as a date at noon in `calendar`, for display.
	func date(in calendar: Calendar = .current) -> Date? {
		calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
	}

	static func < (lhs: Self, rhs: Self) -> Bool {
		if lhs.year != rhs.year {
			return lhs.year < rhs.year
		}
		if lhs.month != rhs.month {
			return lhs.month < rhs.month
		}
		return lhs.day < rhs.day
	}
}
