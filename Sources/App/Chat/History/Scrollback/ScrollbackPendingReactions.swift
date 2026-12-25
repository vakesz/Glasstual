// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The changes to reactions one view is still waiting to store, oldest first.

 A change waits from the moment it is asked for until a stored line has taken
 it, because its message can be stored later, by a history page fetched
 afterwards or a line still rendering. Everybody in a channel can add to this,
 so the oldest change is dropped past the limit. */
struct ScrollbackPendingReactions {
	let limit: Int
	private var changes: [MessageIdentifierKey: [Change]] = [:]
	/// Which message each change is for, in the order the changes arrived.
	private var order: [(id: Int, message: MessageIdentifierKey)] = []
	private var nextIdentifier = 0

	struct Change {
		let id: Int
		let update: ReactionUpdate
	}

	init(limit: Int) {
		self.limit = max(1, limit)
	}

	var count: Int {
		order.count
	}

	/// The changes waiting for `message`, in the order they are applied.
	func changes(for message: MessageIdentifierKey) -> [Change] {
		changes[message] ?? []
	}

	/// Adds `update` as the newest change, and answers with what names it.
	mutating func add(_ update: ReactionUpdate, to message: MessageIdentifierKey) -> Int {
		let identifier = nextIdentifier
		nextIdentifier += 1
		changes[message, default: []].append(Change(id: identifier, update: update))
		order.append((identifier, message))
		if order.count > limit, let oldest = order.first {
			remove(oldest.id, for: oldest.message)
		}
		return identifier
	}

	/// A stored line took the change.
	mutating func remove(_ identifier: Int, for message: MessageIdentifierKey) {
		guard let index = changes[message]?.firstIndex(where: { $0.id == identifier }) else { return }
		changes[message]?.remove(at: index)
		if changes[message]?.isEmpty == true {
			changes.removeValue(forKey: message)
		}
		order.removeAll { $0.id == identifier }
	}

	/// The message was deleted, and takes no reactions.
	mutating func removeAll(for message: MessageIdentifierKey) {
		guard changes.removeValue(forKey: message) != nil else { return }
		order.removeAll { $0.message == message }
	}
}
