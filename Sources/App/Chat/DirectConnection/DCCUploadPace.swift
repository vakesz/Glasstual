// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Holds one upload to a number of bytes per second.

 Each block reserves the time it takes at the limit, and the next one waits for
 that time to pass. Time nothing was sent in is not saved up, so a transfer that
 was idle does not follow with a burst. */
nonisolated struct DCCUploadPace {
	let bytesPerSecond: UInt64
	private var next: ContinuousClock.Instant?

	init(bytesPerSecond: UInt64) {
		self.bytesPerSecond = max(1, bytesPerSecond)
	}

	/// How much to send at once: small enough at a low limit that the bytes go
	/// out several times a second.
	var blockSize: Int {
		Int(min(UInt64(DCCTransport.bufferSize), max(4 * 1024, bytesPerSecond / 4)))
	}

	/// When the block after this one may go out, given that this one of
	/// `byteCount` bytes goes out at `now`.
	mutating func nextBlock(after byteCount: Int, sentAt now: ContinuousClock.Instant) -> ContinuousClock.Instant {
		let start = next.map { max($0, now) } ?? now
		let following = start + .seconds(Double(byteCount) / Double(bytesPerSecond))
		next = following
		return following
	}
}
