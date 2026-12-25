// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The people who answered one message with each emoji.
typealias ReactionsByEmoji = [String: [String]]

/** The reactions to the messages the transcript holds, by the message they
 answer. It is what a row's reactions are drawn from.

 Reactions come in three ways: ``record(_:from:forMessage:caseMapping:)`` and
 ``withdraw(_:from:forMessage:caseMapping:)`` for what the connection carries,
 and ``adopt(_:forMessage:caseMapping:)`` for what a stored line already had. A
 withdrawal is remembered, because the stored line it contradicts can be read
 after it, or read again.

 An entry is dropped when the last row of its message goes, otherwise the ledger
 grows for as long as the process runs. Which messages still have a row is the
 transcript's question, so a caller answers it with the `stillHeld` predicate.

 The caps are enforced here rather than at the wire: a reaction is an emoji
 sent by a stranger, and neither its length, the number of people who send it
 nor the number of different reactions one message collects is bounded by
 anything the server promises. Nicknames are compared as the server compares
 them, so one person counts once whatever the casing. */
nonisolated struct TranscriptReactionLedger: Sendable {
	/// The longest reaction kept, in UTF-16 units. A reaction is an emoji, and
	/// the longest sequences in use are a few dozen units.
	static let maximumReactionLength = 64
	/// How many people one reaction on one message records.
	static let maximumReactorsPerReaction = 256
	/// How many different reactions one message records. A reaction that is
	/// already recorded still gains reactors once the message is at this cap.
	static let maximumReactionsPerMessage = 32

	private struct Entry {
		var reactions: ReactionsByEmoji = [:]
		/// Who took each reaction back, casefolded, under the same caps.
		var withdrawn: [String: Set<String>] = [:]

		mutating func noteWithdrawal(of emoji: String, by name: String) {
			guard withdrawn[emoji] != nil || withdrawn.count < maximumReactionsPerMessage,
			      withdrawn[emoji, default: []].count < maximumReactorsPerReaction
			else { return }
			withdrawn[emoji, default: []].insert(name)
		}

		/// `reactions` without the people who have taken theirs back.
		func removingWithdrawn(
			from reactions: ReactionsByEmoji, caseMapping: ISupportCaseMapping
		) -> ReactionsByEmoji {
			guard withdrawn.isEmpty == false else { return reactions }
			return reactions.reduce(into: [:]) { result, reaction in
				let names = withdrawn[reaction.key] ?? []
				let remaining = reaction.value.filter {
					names.contains(IRCCaseFolding.fold($0, using: caseMapping)) == false
				}
				result[reaction.key] = remaining.isEmpty ? nil : remaining
			}
		}
	}

	private var entries: [MessageIdentifierKey: Entry] = [:]

	/// Everything recorded, for joining to the rows a replay drew.
	var all: [MessageIdentifierKey: ReactionsByEmoji] {
		entries.mapValues(\.reactions)
	}

	/// What the message carries now: empty when every reaction to it was taken
	/// back, `nil` when nothing is known of it.
	func reactions(forMessage messageIdentifier: String) -> ReactionsByEmoji? {
		entries[MessageIdentifierKey(messageIdentifier)]?.reactions
	}

	/** Records `wireEmoji` from `nickname`, and returns every reaction the
	 message now carries — what a drawn row is updated with. `nil` where the
	 reaction was refused: an empty emoji after sanitising, one longer than the
	 cap, a nameless sender, a message already answered by as many different
	 reactions as it records, or by as many people as one reaction records. */
	mutating func record(
		_ wireEmoji: String,
		from nickname: String,
		forMessage messageIdentifier: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji? {
		guard let emoji = Self.recordableEmoji(wireEmoji), !nickname.isEmpty, !messageIdentifier.isEmpty else {
			return nil
		}
		let key = MessageIdentifierKey(messageIdentifier)
		let name = IRCCaseFolding.fold(nickname, using: caseMapping)
		var entry = entries[key] ?? Entry()
		guard entry.reactions[emoji] != nil || entry.reactions.count < Self.maximumReactionsPerMessage
		else { return nil }
		var nicknames = entry.reactions[emoji] ?? []
		if nicknames.contains(where: { IRCCaseFolding.fold($0, using: caseMapping) == name }) == false {
			guard nicknames.count < Self.maximumReactorsPerReaction else { return nil }
			nicknames.append(nickname)
		}
		entry.reactions[emoji] = nicknames
		entry.withdrawn[emoji]?.remove(name)
		entries[key] = entry
		return entry.reactions
	}

	/** Takes back `wireEmoji` from `nickname`, and returns every reaction the
	 message still carries. An emoji nobody is left on goes. `nil` where that
	 person was not recorded with it, so nothing drawn changes. */
	mutating func withdraw(
		_ wireEmoji: String,
		from nickname: String,
		forMessage messageIdentifier: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji? {
		guard let emoji = Self.recordableEmoji(wireEmoji), !nickname.isEmpty, !messageIdentifier.isEmpty else {
			return nil
		}
		let key = MessageIdentifierKey(messageIdentifier)
		let name = IRCCaseFolding.fold(nickname, using: caseMapping)
		var entry = entries[key] ?? Entry()
		entry.noteWithdrawal(of: emoji, by: name)
		let nicknames = entry.reactions[emoji] ?? []
		let remaining = nicknames.filter { IRCCaseFolding.fold($0, using: caseMapping) != name }
		entry.reactions[emoji] = remaining.isEmpty ? nil : remaining
		entries[key] = entry
		return remaining.count == nicknames.count ? nil : entry.reactions
	}

	/** Takes in the reactions a stored line carries, and returns every reaction
	 the message now has — what its row is drawn with.

	 The stored people come first, without the ones who have taken their
	 reaction back. The same line can be adopted any number of times. */
	mutating func adopt(
		_ stored: ReactionsByEmoji,
		forMessage messageIdentifier: String,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji {
		let key = MessageIdentifierKey(messageIdentifier)
		guard stored.isEmpty == false, messageIdentifier.isEmpty == false else {
			return entries[key]?.reactions ?? stored
		}
		var entry = entries[key] ?? Entry()
		let known = Self.merging(
			entry.removingWithdrawn(from: stored, caseMapping: caseMapping), into: [:], caseMapping: caseMapping
		)
		entry.reactions = Self.merging(entry.reactions, into: known, caseMapping: caseMapping)
		entries[key] = entry
		return entry.reactions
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
		var entry = entries[key] ?? Entry()
		let earlier = entry.removingWithdrawn(from: previous.reactions, caseMapping: caseMapping)
		for (emoji, names) in previous.withdrawn {
			let present = Set((entry.reactions[emoji] ?? []).map { IRCCaseFolding.fold($0, using: caseMapping) })
			for name in names.subtracting(present) {
				entry.noteWithdrawal(of: emoji, by: name)
			}
		}
		entry.reactions = Self.merging(
			earlier, into: entry.reactions, addedReactorsFirst: true, caseMapping: caseMapping
		)
		entries[key] = entry
	}

	/// The emoji as it is recorded, or `nil` where there is nothing to record or
	/// it is longer than the cap.
	private static func recordableEmoji(_ wireEmoji: String) -> String? {
		let emoji = ControlCharacterDisposition.singleLine(wireEmoji)
		return emoji.isEmpty || emoji.utf16.count > maximumReactionLength ? nil : emoji
	}

	/** `existing` with `added` joined in, each person once per reaction.

	 Both caps hold. A reaction `existing` does not have yet is added, in sorted
	 order, only while there is room for another, and people are appended only
	 up to the per-reaction cap. `addedReactorsFirst` puts the people in `added`
	 ahead of the ones already there. */
	static func merging(
		_ added: ReactionsByEmoji,
		into existing: ReactionsByEmoji,
		addedReactorsFirst: Bool = false,
		caseMapping: ISupportCaseMapping = .rfc1459
	) -> ReactionsByEmoji {
		var merged = existing
		for (emoji, reactors) in added.sorted(by: { $0.key < $1.key }) where !reactors.isEmpty {
			guard merged[emoji] != nil || merged.count < maximumReactionsPerMessage else { continue }
			let current = merged[emoji] ?? []
			var nicknames = addedReactorsFirst ? reactors : current
			var names = Set(nicknames.map { IRCCaseFolding.fold($0, using: caseMapping) })
			for nickname in addedReactorsFirst ? current : reactors {
				guard nicknames.count < maximumReactorsPerReaction else { break }
				if names.insert(IRCCaseFolding.fold(nickname, using: caseMapping)).inserted {
					nicknames.append(nickname)
				}
			}
			merged[emoji] = nicknames
		}
		return merged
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
