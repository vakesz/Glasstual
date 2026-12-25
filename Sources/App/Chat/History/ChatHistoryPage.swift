// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** One message's place in a conversation's history.

 Both halves are kept, because which of them the server can be asked with is
 only known when a request goes out, and may change when it refuses one. */
nonisolated struct ChatHistoryPosition: Equatable, Sendable {
	var messageIdentifier: String?
	var time: Date?

	/// How a request names this place on the server, or `nil` when neither half
	/// can be used there.
	func reference(support: ChatHistoryReferenceSupport) -> ChatHistoryReference? {
		.preferred(messageIdentifier: messageIdentifier, timestamp: time, support: support)
	}
}

/// What a page of history held, as far as asking for the next one goes.
nonisolated struct ChatHistoryPage: Equatable, Sendable {
	/// Set on a batch whose page is the last one in the direction asked for.
	static let endTag = "draft/chathistory-end"
	/// Set on a message sent along to explain another one, not as part of the page.
	static let contextTag = "draft/chathistory-context"

	/// The page's messages in the order they came. Context messages are left out.
	var positions: [ChatHistoryPosition] = []
	/// Whether the server said that nothing follows this page.
	var isEnd = false
	/// Whether the page holds events, such as people joining, which the
	/// settings may hide.
	var holdsEvents = false

	/// Whether the page holds `position`, or something at least as old.
	func reaches(_ position: ChatHistoryPosition) -> Bool {
		if let identifier = position.messageIdentifier, positions.contains(where: { $0.messageIdentifier == identifier }) {
			return true
		}
		guard let first = positions.first?.time, let time = position.time else { return false }
		return first <= time
	}
}

/// Messages the server holds that were never fetched: everything after
/// `after` and before `before`, both excluded. Without a `before` they reach
/// up to the live end.
nonisolated struct ChatHistoryGap: Equatable, Sendable {
	let after: ChatHistoryPosition
	let before: ChatHistoryPosition?

	/// Whether a catch-up from `position` asks for all of it: the gap reaches to
	/// the end, and nothing was read since the line it begins after.
	/// A catch-up without an identifier starts a little before the known time.
	func isCovered(byCatchingUpFrom position: ChatHistoryPosition) -> Bool {
		guard before == nil else { return false }
		if let start = after.messageIdentifier, start == position.messageIdentifier {
			return true
		}
		guard let start = after.time, let known = position.time else { return false }
		let fuzz = position.messageIdentifier == nil ? ChatHistoryCatchUp.timestampFuzz : 0
		return known.addingTimeInterval(-fuzz) <= start
	}

	/// One gap that covers this one and `other`. What lies between the two may
	/// be fetched again, and is dropped on arrival.
	func merged(with other: ChatHistoryGap) -> ChatHistoryGap {
		let otherIsOlder = switch (after.time, other.after.time) {
		case let (time?, otherTime?): otherTime < time
		default: false
		}
		var end = before
		if let before, let otherBefore = other.before {
			if let time = before.time, let otherTime = otherBefore.time, otherTime > time {
				end = otherBefore
			}
		} else {
			end = nil
		}
		return ChatHistoryGap(after: otherIsOlder ? other.after : after, before: end)
	}
}

/// One page a catch-up or a gap fill asks for, before it is known how the
/// server wants its messages named.
nonisolated enum ChatHistoryPageRequest: Equatable, Sendable {
	case latest
	case after(ChatHistoryPosition)
	case between(ChatHistoryPosition, ChatHistoryPosition)

	func command(target: String, limit: UInt, support: ChatHistoryReferenceSupport) -> ChatHistoryCommand? {
		switch self {
		case .latest:
			return .latest(target: target, after: .unbounded, limit: limit)
		case let .after(position):
			return position.reference(support: support).map { .after(target: target, $0, limit: limit) }
		case let .between(first, second):
			guard let first = first.reference(support: support), let second = second.reference(support: support) else { return nil }
			return .between(target: target, first, second, limit: limit)
		}
	}
}

/// What a catch-up or a gap fill wants done next.
nonisolated enum ChatHistoryPagingStep: Equatable, Sendable {
	case send(ChatHistoryPageRequest)
	case finished
	/// Paging stopped before reaching the end; `gap` is what is left.
	case finishedWithGap(ChatHistoryGap)
}
