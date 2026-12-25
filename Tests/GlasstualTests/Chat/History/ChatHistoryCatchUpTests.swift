// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

private nonisolated let start = Date(timeIntervalSince1970: 1_793_260_800)

/// The message `name`, `seconds` after the start of the test's history.
private nonisolated func position( // nonisolated: pure
	_ name: String,
	_ seconds: TimeInterval = 0
) -> ChatHistoryPosition {
	ChatHistoryPosition(messageIdentifier: name, time: start.addingTimeInterval(seconds))
}

private nonisolated func page( // nonisolated: pure
	_ positions: ChatHistoryPosition...,
	isEnd: Bool = false
) -> ChatHistoryPage {
	ChatHistoryPage(positions: positions, isEnd: isEnd)
}

@Suite("Chat history catch-up and gap fill")
struct ChatHistoryCatchUpTests {
	private let everything = ChatHistoryReferenceSupport(timestamps: true, messageIdentifiers: true)
	private let timesOnly = ChatHistoryReferenceSupport(timestamps: true, messageIdentifiers: false)

	@Test("A request names its position by identifier where the server takes those, and otherwise by a time five seconds early")
	func knownReferences() {
		let request = ChatHistoryCatchUp(known: position("abc")).start()

		#expect(request.command(target: "#c", limit: 100, support: everything)
			== .after(target: "#c", .messageIdentifier("abc"), limit: 100))
		#expect(request.command(target: "#c", limit: 100, support: timesOnly)
			== .after(target: "#c", .timestamp(start.addingTimeInterval(-5)), limit: 100))
	}

	@Test("A page of any size asks for the next one; an empty page finishes")
	func emptyPageFinishes() {
		var catchUp = ChatHistoryCatchUp(known: position("a"))
		#expect(catchUp.receivedPage(page(position("b", 1), position("c", 2))) == .send(.after(position("c", 2))))
		#expect(catchUp.receivedPage(page(position("d", 3))) == .send(.after(position("d", 3))))
		#expect(catchUp.receivedPage(page()) == .finished)
	}

	@Test("A page the server marks as the last one finishes at once")
	func endTagFinishes() {
		var catchUp = ChatHistoryCatchUp(known: position("a"))
		#expect(catchUp.receivedPage(page(position("b", 1), isEnd: true)) == .finished)
	}

	@Test("A server that repeats its page is not asked again")
	func repeatedPageFinishes() {
		var catchUp = ChatHistoryCatchUp(known: position("a"))
		#expect(catchUp.receivedPage(page(position("b", 1))) == .send(.after(position("b", 1))))
		#expect(catchUp.receivedPage(page(position("b", 1))) == .finished)
	}

	@Test("After the page cap the live end is fetched and what lies between becomes a gap")
	func capRecordsAGap() {
		var catchUp = ChatHistoryCatchUp(known: position("a"), maximumPages: 2)
		#expect(catchUp.receivedPage(page(position("b", 1))) == .send(.after(position("b", 1))))
		#expect(catchUp.receivedPage(page(position("c", 2))) == .send(.latest))
		#expect(catchUp.receivedPage(page(position("y", 8), position("z", 9)))
			== .finishedWithGap(ChatHistoryGap(after: position("c", 2), before: position("y", 8))))
	}

	@Test("A live end that reaches back to the last page leaves no gap", arguments: [
		page(position("c", 2), position("z", 9)),
		page(position("older", 1), position("z", 9)),
		page(),
	])
	func liveEndThatOverlapsLeavesNoGap(_ liveEnd: ChatHistoryPage) {
		var catchUp = ChatHistoryCatchUp(known: position("a"), maximumPages: 1)
		#expect(catchUp.receivedPage(page(position("c", 2))) == .send(.latest))
		#expect(catchUp.receivedPage(liveEnd) == .finished)
	}

	@Test("A gap fill pages between its bounds and stops where a catch-up does, or at the gap's end")
	func gapFillPaging() {
		var fill = ChatHistoryGapFill(gap: ChatHistoryGap(after: position("a"), before: position("z", 9)))
		#expect(fill.start() == .between(position("a"), position("z", 9)))
		#expect(fill.receivedPage(page(position("m", 4))) == .send(.between(position("m", 4), position("z", 9))))
		var reached = fill
		#expect(reached.receivedPage(page(position("z", 9))) == .finished)
		#expect(fill.receivedPage(page()) == .finished)
	}

	@Test("A gap that reaches the live end is filled with AFTER")
	func openEndedGapFill() {
		var fill = ChatHistoryGapFill(gap: ChatHistoryGap(after: position("a"), before: nil))
		#expect(fill.start() == .after(position("a")))
		#expect(fill.receivedPage(page(position("m", 4))) == .send(.after(position("m", 4))))
	}

	@Test("A gap fill that reaches its cap hands back what is left")
	func gapFillCap() {
		var fill = ChatHistoryGapFill(gap: ChatHistoryGap(after: position("a"), before: position("z", 9)), maximumPages: 1)
		#expect(fill.receivedPage(page(position("b", 1)))
			== .finishedWithGap(ChatHistoryGap(after: position("b", 1), before: position("z", 9))))
	}

	@Test("Two gaps join into one from the older start to the newer end, and no end wins")
	func gapsMerge() {
		let first = ChatHistoryGap(after: position("a", 1), before: position("c", 3))
		let second = ChatHistoryGap(after: position("e", 5), before: position("g", 7))
		let open = ChatHistoryGap(after: position("i", 9), before: nil)

		#expect(first.merged(with: second) == ChatHistoryGap(after: position("a", 1), before: position("g", 7)))
		#expect(second.merged(with: first) == first.merged(with: second))
		#expect(first.merged(with: open) == ChatHistoryGap(after: position("a", 1), before: nil))
		#expect(open.merged(with: first) == ChatHistoryGap(after: position("a", 1), before: nil))
	}
}
