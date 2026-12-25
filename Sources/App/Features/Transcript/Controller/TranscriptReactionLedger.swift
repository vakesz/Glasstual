// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The reactions to the messages the transcript holds, by the message they
 answer. It is what a row's reactions are drawn from.

 Reactions come in three ways: ``record(_:from:forMessage:at:isReplayed:caseMapping:)``
 and ``withdraw(_:from:forMessage:at:isReplayed:caseMapping:)`` for what the
 connection carries, and ``adopt(_:changeDates:forMessage:caseMapping:)`` for
 what a stored line already had. A withdrawal is remembered, because the stored
 line it contradicts can be read after it, or read again. How two accounts of
 one message are joined, and how much of it is kept, is ``MessageReactions``' to
 say, which is also what the stored line is changed with.

 An entry is dropped when the last row of its message goes, otherwise the ledger
 grows for as long as the process runs. Which messages still have a row is the
 transcript's question, so a caller answers it with the `stillHeld` predicate. */
nonisolated struct TranscriptReactionLedger: Sendable {
	private var entries: [MessageIdentifierKey: MessageReactions] = [:]

	/// Everything recorded, for joining to the rows a replay drew.
	var all: [MessageIdentifierKey: ReactionsByEmoji] {
		entries.mapValues(\.people)
	}

	/// What the message carries now: empty when every reaction to it was taken
	/// back, `nil` when nothing is known of it.
	func reactions(forMessage messageIdentifier: String) -> ReactionsByEmoji? {
		entries[MessageIdentifierKey(messageIdentifier)]?.people
	}

	/// Applies `update` to a message, and returns every reaction it now
	/// carries. `nil` where the update was refused.
	mutating func apply(_ update: ReactionUpdate, toMessage messageIdentifier: String) -> ReactionsByEmoji? {
		guard messageIdentifier.isEmpty == false else { return nil }
		let key = MessageIdentifierKey(messageIdentifier)
		var entry = entries[key] ?? MessageReactions()
		guard entry.apply(update) else { return nil }
		entries[key] = entry
		return entry.people
	}

	/** Records `wireEmoji` from `nickname`, and returns every reaction the
	 message now carries — what a drawn row is updated with. `nil` where the
	 reaction was refused. */
	mutating func record(
		_ wireEmoji: String,
		from nickname: String,
		forMessage messageIdentifier: String,
		at date: Date = Date(),
		isReplayed: Bool = false,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji? {
		apply(
			ReactionUpdate(
				action: .reaction(.added(wireEmoji)), nickname: nickname, date: date, isReplayed: isReplayed,
				caseMapping: caseMapping
			),
			toMessage: messageIdentifier
		)
	}

	/** Takes back `wireEmoji` from `nickname`, and returns every reaction the
	 message still carries. An emoji nobody is left on goes. `nil` where that
	 person was not recorded with it, so nothing drawn changes. */
	mutating func withdraw(
		_ wireEmoji: String,
		from nickname: String,
		forMessage messageIdentifier: String,
		at date: Date = Date(),
		isReplayed: Bool = false,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji? {
		let previous = reactions(forMessage: messageIdentifier) ?? [:]
		let remaining = apply(
			ReactionUpdate(
				action: .reaction(.withdrawn(wireEmoji)), nickname: nickname, date: date, isReplayed: isReplayed,
				caseMapping: caseMapping
			),
			toMessage: messageIdentifier
		)
		return remaining == previous ? nil : remaining
	}

	/// Gives the reactions of somebody who changed nickname to the new name,
	/// and returns the messages they are on.
	mutating func rename(_ update: ReactionUpdate) -> [String] {
		guard case .renamed = update.action else { return [] }
		return entries.keys.map(\.rawValue).filter { apply(update, toMessage: $0) != nil }
	}

	/** Takes in the reactions a stored line carries, and returns every reaction
	 the message now has — what its row is drawn with.

	 The stored people come first, without the ones who have taken their
	 reaction back. The same line can be adopted any number of times. */
	mutating func adopt(
		_ stored: ReactionsByEmoji,
		changeDates: MessageReactions.ChangeDates = [:],
		forMessage messageIdentifier: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji {
		let key = MessageIdentifierKey(messageIdentifier)
		guard !stored.isEmpty || !changeDates.isEmpty, messageIdentifier.isEmpty == false else {
			return entries[key]?.people ?? stored
		}
		var entry = entries[key] ?? MessageReactions()
		entry.adopt(
			MessageReactions(people: stored, changeDates: changeDates, caseMapping: caseMapping),
			caseMapping: caseMapping
		)
		entries[key] = entry
		return entry.people
	}

	/** Copies what `previousIdentifier` recorded onto `messageIdentifier`, for a
	 row whose identity changed — a local echo the server acknowledged under
	 its own identifier. The earlier reactors come first, as they were drawn,
	 and what was recorded under the new identifier wins where the two disagree.
	 The previous entry stays until `forget(_:stillHeld:)` finds no row left
	 for it. */
	mutating func carry(
		from previousIdentifier: String,
		to messageIdentifier: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) {
		let previousKey = MessageIdentifierKey(previousIdentifier)
		let key = MessageIdentifierKey(messageIdentifier)
		guard previousKey != key, !messageIdentifier.isEmpty,
		      let previous = entries[previousKey]
		else {
			return
		}
		entries[key, default: MessageReactions()].carry(from: previous, caseMapping: caseMapping)
	}

	/// Drops what `identifiers` recorded, except where the transcript still
	/// holds a row for the message.
	mutating func forget(_ identifiers: [String], stillHeld: (String) -> Bool) {
		for identifier in identifiers where entries[MessageIdentifierKey(identifier)] != nil {
			guard stillHeld(identifier) == false else { continue }
			entries.removeValue(forKey: MessageIdentifierKey(identifier))
		}
	}

	mutating func removeAll() {
		entries.removeAll()
	}
}
