// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Logging alert throttle")
struct FileLogAlertThrottleTests {
	@Test("Alerts do not stack and remain throttled for five minutes after presentation")
	func oneAlertEveryFiveMinutes() {
		var throttle = FileLogAlertThrottle()
		let date = Date()
		let initial = throttle.begin(at: date)
		#expect(initial)
		let stacked = throttle.begin(at: date.addingTimeInterval(600))
		#expect(!stacked)
		throttle.dismiss()
		let beforeFirstInterval = throttle.begin(at: date.addingTimeInterval(299))
		#expect(!beforeFirstInterval)
		let firstInterval = throttle.begin(at: date.addingTimeInterval(300))
		#expect(firstInterval)
		throttle.dismiss()
		let beforeSecondInterval = throttle.begin(at: date.addingTimeInterval(599))
		#expect(!beforeSecondInterval)
		let secondInterval = throttle.begin(at: date.addingTimeInterval(600))
		#expect(secondInterval)
	}
}
