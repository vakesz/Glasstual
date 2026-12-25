// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The replies left half-written, each with the item it was started in.

 A reply belongs to one conversation, and a private one must not follow the
 reader into another. The text waits here together with whom it is for, so
 neither comes back without the other. */
struct InputReplyDrafts {
	struct Draft {
		let reply: InputReply
		let text: NSAttributedString
	}

	private var drafts: [String: Draft] = [:]

	mutating func keep(_ reply: InputReply, text: NSAttributedString, forItem identifier: String) {
		drafts[identifier] = Draft(reply: reply, text: NSAttributedString(attributedString: text))
	}

	/// The draft left in an item, which leaves the store with it.
	mutating func take(forItem identifier: String) -> Draft? {
		drafts.removeValue(forKey: identifier)
	}

	mutating func discard(forItems identifiers: [String]) {
		for identifier in identifiers {
			drafts[identifier] = nil
		}
	}
}
