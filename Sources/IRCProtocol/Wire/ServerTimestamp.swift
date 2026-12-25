// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The largest `@time=` a bouncer's Unix timestamp may carry.

 The tag is read as whole seconds, and 1e11 of them is the year 5138: past that
 the value is not a time at all. It matters because the tag is server-supplied
 text — a forty-digit one parses to a `Double` that no later narrowing can
 survive, and `Int64(_:)` traps on it rather than reporting the overflow. */
private nonisolated let maximumServerTimeInterval: Double = 1e11

/** How far a bouncer's `server-time` may run behind arrival and still be live.

 A bouncer replays without a batch, so the only thing separating playback from
 a line that took a moment to reach the session is how old the server time is. */
nonisolated let liveServerTimeTolerance: TimeInterval = 30

/// Whether a line is replayed history rather than something happening now.
nonisolated func messageIsReplayed( // nonisolated: pure
	serverTime: Date,
	arrivedAt: Date,
	inReplayBatch: Bool,
	isKnownBouncer: Bool = false
) -> Bool {
	inReplayBatch || (isKnownBouncer && arrivedAt.timeIntervalSince(serverTime) > liveServerTimeTolerance)
}

/** A wire parameter carrying whole Unix seconds, read as a date.

 RPL_TOPICWHOTIME, RPL_WHOISIDLE and the mode-list numerics all end in a
 timestamp the server generated, which is no more trustworthy than the
 `@time=` tag. `nil` means the server said nothing usable, so that the caller
 leaves the date out rather than print a wrong one. */
public nonisolated func ircWireTimestampDate(from value: String) -> Date? { // nonisolated: pure
	guard let seconds = Double(value), seconds.isFinite,
	      abs(seconds) <= maximumServerTimeInterval
	else {
		return nil
	}

	return Date(timeIntervalSince1970: seconds)
}

private nonisolated let digitsAndPoint = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "."))

/** A `time` (or bouncer `t`) tag read as a date, or `nil` when it carries no
 timestamp the session can act on.

 Two spellings reach this: the specification's `YYYY-MM-DDThh:mm:ss.sssZ`, which
 common servers may also send to whole seconds, and the bare Unix seconds a
 bouncer sends. Either way a replayed line is filed when it was said rather than
 when it arrived. */
nonisolated func serverTimeDate(from value: String) -> Date? { // nonisolated: pure
	if value.unicodeScalars.allSatisfy(digitsAndPoint.contains) {
		return ircWireTimestampDate(from: value)
	}

	return ISO8601Timestamp.date(from: value)
}
