// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Filling a recorded gap, oldest first: `BETWEEN` pages where the gap has an
 end, `AFTER` pages where it reaches the live end.

 It stops where a catch-up does, or when a page reaches the gap's end; after
 `maximumPages` pages what is still missing is handed back as a smaller gap. */
nonisolated struct ChatHistoryGapFill: Equatable, Sendable {
	let maximumPages: Int
	private(set) var gap: ChatHistoryGap
	private var pages = 0

	init(gap: ChatHistoryGap, maximumPages: Int = 10) {
		self.gap = gap
		self.maximumPages = max(maximumPages, 1)
	}

	func start() -> ChatHistoryPageRequest {
		gap.before.map { .between(gap.after, $0) } ?? .after(gap.after)
	}

	mutating func receivedPage(_ page: ChatHistoryPage) -> ChatHistoryPagingStep {
		pages += 1
		guard page.isEnd == false, let last = page.positions.last, last != gap.after, last != gap.before else {
			return .finished
		}
		gap = ChatHistoryGap(after: last, before: gap.before)
		guard pages < maximumPages else {
			return .finishedWithGap(gap)
		}
		return .send(start())
	}
}
