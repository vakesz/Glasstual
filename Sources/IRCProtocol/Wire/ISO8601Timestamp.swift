// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The one ISO 8601 representation the protocol layer reads and writes: UTC,
/// to the millisecond.
public nonisolated enum ISO8601Timestamp {
	private static let style = Date.ISO8601FormatStyle(
		includingFractionalSeconds: true,
		timeZone: TimeZone(identifier: "UTC") ?? .gmt
	)

	/** Half a millisecond, added before formatting so that the fraction rounds.

	 `Date.ISO8601FormatStyle` truncates the fractional seconds, and a
	 millisecond figure is rarely exact in binary: the nearest `Double` to
	 `…20.123` sits just below it, so the stamp would come out `…20.122`. A
	 millisecond is a difference a server acts on -- MARKREAD and CHATHISTORY
	 both compare these stamps, and a CTCP TIME reply is read by whoever
	 asked. */
	private static let millisecondRoundingBias: TimeInterval = 0.000_5

	public static func string(from date: Date) -> String {
		style.format(date.addingTimeInterval(millisecondRoundingBias))
	}

	public static func date(from string: String) -> Date? {
		try? style.parse(string)
	}
}
