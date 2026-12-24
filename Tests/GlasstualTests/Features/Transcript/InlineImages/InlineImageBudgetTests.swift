// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Inline image budget")
@MainActor
struct InlineImageBudgetTests {
	@Test("A request past the limit starts when an earlier one ends")
	func waitingRequestStartsWhenAPlaceIsFree() throws {
		let budget = InlineImageBudget(maximumRequests: 2)
		var started: [String] = []
		let first = try #require(budget.request(view: "view", bytes: 10) { _ in started.append("first") })
		_ = try #require(budget.request(view: "view", bytes: 10) { _ in started.append("second") })
		_ = try #require(budget.request(view: "view", bytes: 10) { _ in started.append("third") })
		#expect(started == ["first", "second"])
		#expect(budget.waitingCount == 1)

		budget.retain(first, bytes: 5)

		#expect(started == ["first", "second", "third"])
		#expect(budget.waitingCount == 0)
		#expect(budget.activeCount == 2)
		#expect(budget.entryCount == 3)
	}

	@Test("A view at its own limit does not hold back another view's requests")
	func fullViewDoesNotBlockAnother() throws {
		let budget = InlineImageBudget(maximumViewRequests: 1)
		var started: [String] = []
		let busy = try #require(budget.request(view: "busy", bytes: 10) { _ in started.append("busy 1") })
		_ = try #require(budget.request(view: "busy", bytes: 10) { _ in started.append("busy 2") })
		_ = try #require(budget.request(view: "quiet", bytes: 10) { _ in started.append("quiet") })
		#expect(started == ["busy 1", "quiet"])

		budget.release(busy)

		#expect(started == ["busy 1", "quiet", "busy 2"])
	}

	@Test("Cancelling a waiting request never starts it")
	func cancelledWaitingRequestNeverStarts() throws {
		let budget = InlineImageBudget(maximumRequests: 1)
		var startedSecond = false
		let first = try #require(budget.request(view: "view", bytes: 10) { _ in })
		let second = try #require(budget.request(view: "view", bytes: 10) { _ in startedSecond = true })

		budget.release(second)
		budget.release(first)

		#expect(startedSecond == false)
		#expect(budget.waitingCount == 0)
		#expect(budget.entryCount == 0)
	}

	@Test("A start that gives its place back at once leaves nothing behind and lets the next one start")
	func startThatReleasesSynchronously() throws {
		let budget = InlineImageBudget(maximumRequests: 1)
		var started = 0
		let first = try #require(budget.request(view: "view", bytes: 10) { _ in })
		for _ in 0 ..< 3 {
			_ = try #require(budget.request(view: "view", bytes: 10) { identifier in
				started += 1
				budget.release(identifier)
			})
		}

		budget.release(first)

		#expect(started == 3)
		#expect(budget.entryCount == 0)
		#expect(budget.activeCount == 0)
		#expect(budget.waitingCount == 0)
		#expect(budget.reservedByteCount == 0)
	}

	@Test("Requests are refused once as many wait as may")
	func queueIsBounded() throws {
		let budget = InlineImageBudget(maximumRequests: 1)
		let first = try #require(budget.request(view: "view", bytes: 10) { _ in })
		for _ in 0 ..< InlineImageBudget.maximumWaitingRequests {
			_ = try #require(budget.request(view: "view", bytes: 10) { _ in })
		}

		#expect(budget.request(view: "view", bytes: 10) { _ in } == nil)

		budget.release(first)
		#expect(budget.request(view: "view", bytes: 10) { _ in } != nil)
	}

	@Test("A size no place could hold is refused, and one that fits later waits")
	func byteBounds() throws {
		let budget = InlineImageBudget(
			maximumBytes: 100, maximumViewBytes: 60, maximumEntries: 3, maximumViewEntries: 1
		)
		var started: [String] = []
		let first = try #require(budget.request(view: "one", bytes: 60) { _ in started.append("one") })
		budget.retain(first, bytes: 50)
		#expect(budget.request(view: "two", bytes: 61) { _ in } == nil)
		#expect(budget.request(view: "two", bytes: 0) { _ in } == nil)
		#expect(budget.request(view: "two", bytes: nil) { _ in } == nil)
		let sameView = try #require(budget.request(view: "one", bytes: 1) { _ in started.append("one again") })
		let tooLargeForNow = try #require(budget.request(view: "two", bytes: 51) { _ in started.append("two") })
		let second = try #require(budget.request(view: "three", bytes: 50) { _ in started.append("three") })
		#expect(started == ["one", "three"])
		#expect(budget.reservedByteCount == 100)

		budget.release(first)
		budget.release(first)
		#expect(started == ["one", "three", "one again"])
		budget.release(second)
		#expect(started == ["one", "three", "one again", "two"])

		budget.release(sameView)
		budget.release(tooLargeForNow)
		#expect(budget.reservedByteCount == 0)
	}
}
