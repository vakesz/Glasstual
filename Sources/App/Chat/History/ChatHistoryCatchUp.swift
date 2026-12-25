// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Catching a conversation up from the newest line the session has.

 It asks for what came `AFTER` that line, page by page, oldest first, until the
 server says a page is the last one, sends an empty one, or repeats itself. A
 server may send fewer lines than it was asked for, so a short page says
 nothing. After `maximumPages` pages it stops paging forward, asks for the
 latest page instead, and records what lies between as a gap the user can fill
 later. */
nonisolated struct ChatHistoryCatchUp: Equatable, Sendable {
	private enum Phase: Equatable {
		case pagingForward
		case fetchingLiveEnd
		case done
	}

	/// How far the known line's time is moved back, so lines stamped within
	/// clock skew of it are fetched again; duplicates are dropped on arrival.
	static let timestampFuzz: TimeInterval = 5

	let maximumPages: Int
	private var phase = Phase.pagingForward
	private var pages = 0
	/// The newest line this catch-up has, which is where a gap would begin.
	private(set) var lastFilled: ChatHistoryPosition

	init(known: ChatHistoryPosition, maximumPages: Int = 10) {
		self.maximumPages = max(maximumPages, 1)
		lastFilled = ChatHistoryPosition(
			messageIdentifier: known.messageIdentifier,
			time: known.time?.addingTimeInterval(-Self.timestampFuzz)
		)
	}

	func start() -> ChatHistoryPageRequest {
		.after(lastFilled)
	}

	mutating func receivedPage(_ page: ChatHistoryPage) -> ChatHistoryPagingStep {
		switch phase {
		case .done:
			return .finished
		case .fetchingLiveEnd:
			phase = .done
			guard let first = page.positions.first, page.reaches(lastFilled) == false else { return .finished }
			return .finishedWithGap(ChatHistoryGap(after: lastFilled, before: first))
		case .pagingForward:
			pages += 1
			guard let last = page.positions.last, last != lastFilled else {
				phase = .done
				return .finished
			}
			lastFilled = last
			guard page.isEnd == false else {
				phase = .done
				return .finished
			}
			guard pages < maximumPages else {
				phase = .fetchingLiveEnd
				return .send(.latest)
			}
			return .send(.after(last))
		}
	}

	/// What is missing if this catch-up goes no further.
	var remainingGap: ChatHistoryGap {
		ChatHistoryGap(after: lastFilled, before: nil)
	}
}
