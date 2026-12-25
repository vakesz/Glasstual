// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@Suite("DCC upload pace")
struct DCCUploadPaceTests {
	@Test("Each block waits for the one before it to have taken its time at the limit")
	func spacing() {
		var pace = DCCUploadPace(bytesPerSecond: 1024)
		let start = ContinuousClock.now

		#expect(pace.nextBlock(after: 1024, sentAt: start) == start + .seconds(1))
		#expect(pace.nextBlock(after: 512, sentAt: start + .seconds(1)) == start + .milliseconds(1500))
		#expect(pace.nextBlock(after: 512, sentAt: start + .milliseconds(1500)) == start + .seconds(2))
	}

	@Test("Time nothing was sent in does not allow a burst afterwards")
	func idleTime() {
		var pace = DCCUploadPace(bytesPerSecond: 1024)
		let start = ContinuousClock.now
		_ = pace.nextBlock(after: 1024, sentAt: start)

		let later = start + .seconds(60)
		#expect(pace.nextBlock(after: 1024, sentAt: later) == later + .seconds(1))
	}

	@Test("Blocks are smaller at a low limit and never larger than one read", arguments: [
		(UInt64(16 * 1024), 4 * 1024),
		(UInt64(128 * 1024), 32 * 1024),
		(UInt64(100 * 1024 * 1024), DCCTransport.bufferSize),
	])
	func blockSize(bytesPerSecond: UInt64, expected: Int) {
		#expect(DCCUploadPace(bytesPerSecond: bytesPerSecond).blockSize == expected)
	}
}
