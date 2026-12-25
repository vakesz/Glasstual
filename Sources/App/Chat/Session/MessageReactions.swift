// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// The people who answered one message with each emoji.
typealias ReactionsByEmoji = [String: [String]]

/** One change to the reactions of a message.

 It carries everything needed to apply it, so the transcript, the stored line
 and a line that has not been stored yet all come to the same answer. */
nonisolated struct ReactionUpdate: Equatable, Sendable {
	enum Action: Equatable, Sendable {
		case reaction(ReactionChange)
		/// The person took another nickname.
		case renamed(to: String)
	}

	let action: Action
	let nickname: String
	var date = Date()
	/// Whether it happened earlier and is only being repeated from history.
	var isReplayed = false
	/// How the server compares nicknames.
	var caseMapping = ISupportCaseMapping.rfc1459
}

/** The reactions one message carries, and when each person last changed theirs.

 The times keep an old page of history from undoing what is known already: a
 reaction somebody took back stays taken back when the server replays the
 `TAGMSG` that added it. A person with a time who is not in ``people`` has
 withdrawn. Lines stored without times are older than any change.

 The caps are enforced here rather than at the wire: a reaction is an emoji
 sent by a stranger, and neither its length, the number of people who send it
 nor the number of different reactions one message collects is bounded by
 anything the server promises. Nicknames are compared as the server compares
 them, so one person counts once whatever the casing. */
nonisolated struct MessageReactions: Equatable, Sendable {
	/// When each person, casefolded, last changed each reaction.
	typealias ChangeDates = [String: [String: Date]]

	/// The longest reaction kept, in UTF-16 units. A reaction is an emoji, and
	/// the longest sequences in use are a few dozen units.
	static let maximumReactionLength = 64
	/// How many people one reaction on one message records.
	static let maximumReactorsPerReaction = 256
	/// How many different reactions one message records. A reaction that is
	/// already recorded still gains reactors once the message is at this cap.
	static let maximumReactionsPerMessage = 32
	/// How many times one message records, over all of its reactions. A change
	/// past it still counts, but an old page of history could undo it.
	static let maximumChangeDates = 1024

	private(set) var people: ReactionsByEmoji = [:]
	private(set) var changeDates: ChangeDates = [:]

	init() {}

	/// What a line carries, held to the caps: it may have been stored by
	/// another version.
	init(people: ReactionsByEmoji, changeDates: ChangeDates, caseMapping: ISupportCaseMapping = .rfc1459) {
		self.people = Self.merging(people, into: [:], caseMapping: caseMapping)
		for (emoji, dates) in changeDates {
			for (name, date) in dates {
				note(date, of: emoji, by: name)
			}
		}
	}

	/** Applies `update`, and reports whether it was accepted. An accepted update
	 may change nothing.

	 Refused are an empty emoji after sanitising, one longer than the cap, a
	 nameless sender, a reaction past the caps, a replayed change older than
	 what is known, and the new nickname of somebody who has not reacted. */
	mutating func apply(_ update: ReactionUpdate) -> Bool {
		guard update.nickname.isEmpty == false else { return false }
		switch update.action {
		case let .renamed(nickname):
			return rename(update.nickname, to: nickname, at: update.date, caseMapping: update.caseMapping)
		case let .reaction(change):
			guard let emoji = Self.recordableEmoji(change.emoji) else { return false }
			let name = IRCCaseFolding.fold(update.nickname, using: update.caseMapping)
			if update.isReplayed, let known = changeDates[emoji]?[name], update.date < known {
				return false
			}
			switch change {
			case .added:
				guard add(update.nickname, foldedAs: name, to: emoji, caseMapping: update.caseMapping) else { return false }
			case .withdrawn:
				remove(name, from: emoji, caseMapping: update.caseMapping)
			}
			note(update.date, of: emoji, by: name)
			return true
		}
	}

	/** Takes in what a stored line carries.

	 The stored people come first. Where the two disagree about somebody, the
	 later change wins, and this side does when neither is later. The same line
	 can be taken in any number of times. */
	mutating func adopt(_ stored: Self, caseMapping: ISupportCaseMapping) {
		let withdrawals = withdrawals(caseMapping: caseMapping)
		let storedWithdrawals = stored.withdrawals(caseMapping: caseMapping)
		let known = stored.people(caseMapping: caseMapping) { name, emoji in
			withdrawals[emoji]?[name].map { $0 < stored.changeDates[emoji]?[name] ?? .distantPast } ?? true
		}
		let own = people(caseMapping: caseMapping) { name, emoji in
			storedWithdrawals[emoji]?[name].map { $0 <= changeDates[emoji]?[name] ?? .distantPast } ?? true
		}
		people = Self.merging(
			own, into: Self.merging(known, into: [:], caseMapping: caseMapping), caseMapping: caseMapping
		)
		for (emoji, dates) in stored.changeDates {
			for (name, date) in dates {
				note(date, of: emoji, by: name)
			}
		}
	}

	/** Takes in what the same message recorded under an earlier identifier. The
	 earlier reactors come first, as they were drawn, and what this side knows
	 wins where the two disagree. */
	mutating func carry(from earlier: Self, caseMapping: ISupportCaseMapping) {
		let withdrawals = withdrawals(caseMapping: caseMapping)
		let reactors = earlier.people(caseMapping: caseMapping) { name, emoji in withdrawals[emoji]?[name] == nil }
		for (emoji, dates) in earlier.changeDates {
			let names = foldedNames(in: emoji, caseMapping: caseMapping)
			for (name, date) in dates where changeDates[emoji]?[name] == nil && !names.contains(name) {
				note(date, of: emoji, by: name)
			}
		}
		people = Self.merging(reactors, into: people, addedReactorsFirst: true, caseMapping: caseMapping)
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
			var nicknames: [String] = []
			var names: Set<String> = []
			for nickname in addedReactorsFirst ? reactors + current : current + reactors {
				guard nicknames.count < maximumReactorsPerReaction else { break }
				if names.insert(IRCCaseFolding.fold(nickname, using: caseMapping)).inserted {
					nicknames.append(nickname)
				}
			}
			merged[emoji] = nicknames
		}
		return merged
	}

	/// The emoji as it is recorded, or `nil` where there is nothing to record or
	/// it is longer than the cap.
	private static func recordableEmoji(_ wireEmoji: String) -> String? {
		let emoji = ControlCharacterDisposition.singleLine(wireEmoji)
		return emoji.isEmpty || emoji.utf16.count > maximumReactionLength ? nil : emoji
	}

	/// Whether the person called `name`, casefolded, has reacted with `emoji`.
	private func includes(_ name: String, in emoji: String, caseMapping: ISupportCaseMapping) -> Bool {
		people[emoji]?.contains { IRCCaseFolding.fold($0, using: caseMapping) == name } == true
	}

	private func foldedNames(in emoji: String, caseMapping: ISupportCaseMapping) -> Set<String> {
		Set((people[emoji] ?? []).map { IRCCaseFolding.fold($0, using: caseMapping) })
	}

	/// Who took each reaction back, casefolded, and when.
	private func withdrawals(caseMapping: ISupportCaseMapping) -> ChangeDates {
		changeDates.reduce(into: [:]) { result, reaction in
			let names = foldedNames(in: reaction.key, caseMapping: caseMapping)
			result[reaction.key] = reaction.value.filter { names.contains($0.key) == false }
		}
	}

	/// ``people`` with only the ones `isKept` accepts, and without the
	/// reactions nobody is left on.
	private func people(
		caseMapping: ISupportCaseMapping, where isKept: (_ name: String, _ emoji: String) -> Bool
	) -> ReactionsByEmoji {
		people.reduce(into: [:]) { result, reaction in
			let remaining = reaction.value.filter {
				isKept(IRCCaseFolding.fold($0, using: caseMapping), reaction.key)
			}
			result[reaction.key] = remaining.isEmpty ? nil : remaining
		}
	}

	private mutating func add(
		_ nickname: String, foldedAs name: String, to emoji: String, caseMapping: ISupportCaseMapping
	) -> Bool {
		guard people[emoji] != nil || people.count < Self.maximumReactionsPerMessage else { return false }
		guard !includes(name, in: emoji, caseMapping: caseMapping) else { return true }
		guard people[emoji, default: []].count < Self.maximumReactorsPerReaction else { return false }
		people[emoji, default: []].append(nickname)
		return true
	}

	private mutating func remove(_ name: String, from emoji: String, caseMapping: ISupportCaseMapping) {
		let remaining = people[emoji]?.filter { IRCCaseFolding.fold($0, using: caseMapping) != name } ?? []
		people[emoji] = remaining.isEmpty ? nil : remaining
	}

	/// The new name takes the place of the old one, or joins the new one where
	/// that has reacted as well.
	private mutating func rename(
		_ nickname: String, to newNickname: String, at date: Date, caseMapping: ISupportCaseMapping
	) -> Bool {
		guard newNickname.isEmpty == false else { return false }
		let old = IRCCaseFolding.fold(nickname, using: caseMapping)
		let new = IRCCaseFolding.fold(newNickname, using: caseMapping)
		var renamed = false
		for (emoji, nicknames) in people {
			guard let index = nicknames.firstIndex(where: { IRCCaseFolding.fold($0, using: caseMapping) == old }) else {
				continue
			}
			var nicknames = nicknames
			if old != new, includes(new, in: emoji, caseMapping: caseMapping) {
				nicknames.remove(at: index)
			} else {
				nicknames[index] = newNickname
			}
			people[emoji] = nicknames
			note(date, of: emoji, by: old)
			note(date, of: emoji, by: new)
			renamed = true
		}
		return renamed
	}

	/// The later of the two times is kept, so a change that arrives now still
	/// counts when its clock is behind the one before it.
	private mutating func note(_ date: Date, of emoji: String, by name: String) {
		let known = changeDates[emoji]?[name]
		guard known != nil || changeDates.values.reduce(0, { $0 + $1.count }) < Self.maximumChangeDates else { return }
		changeDates[emoji, default: [:]][name] = max(known ?? date, date)
	}
}
