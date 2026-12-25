// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Transcript reaction ledger")
struct TranscriptReactionLedgerTests {
	private struct Entry {
		let emoji: String
		let nickname: String
		let message: String

		init(_ emoji: String, _ nickname: String, _ message: String) {
			self.emoji = emoji
			self.nickname = nickname
			self.message = message
		}
	}

	private func ledger(_ entries: [Entry]) -> TranscriptReactionLedger {
		var ledger = TranscriptReactionLedger()
		for entry in entries {
			_ = ledger.record(entry.emoji, from: entry.nickname, forMessage: entry.message)
		}
		return ledger
	}

	@Test("Carrying moves earlier reactors ahead of those already on the new identifier")
	func carryMergesEarlierFirst() {
		var ledger = ledger([.init("👍", "alice", "old"), .init("👍", "bob", "old"), .init("👍", "carol", "new"), .init("👍", "alice", "new")])
		ledger.carry(from: "old", to: "new")
		#expect(ledger.reactions(forMessage: "new")?["👍"] == ["alice", "bob", "carol"])
	}

	@Test("Carrying onto an identifier with no reactions copies them and keeps the old entry")
	func carryCopies() {
		var ledger = ledger([.init("🎉", "alice", "old")])
		ledger.carry(from: "old", to: "new")
		#expect(ledger.reactions(forMessage: "new") == ["🎉": ["alice"]])
		#expect(ledger.reactions(forMessage: "old") == ["🎉": ["alice"]])
	}

	@Test("Carrying keeps reactions the new identifier has that the old one lacks")
	func carryKeepsOtherEmoji() {
		var ledger = ledger([.init("👍", "alice", "old"), .init("❤️", "bob", "new")])
		ledger.carry(from: "old", to: "new")
		#expect(ledger.reactions(forMessage: "new") == ["👍": ["alice"], "❤️": ["bob"]])
	}

	@Test("Carrying keeps the per-reaction cap, favouring the earlier reactors")
	func carryRespectsCap() throws {
		var ledger = TranscriptReactionLedger()
		let cap = MessageReactions.maximumReactorsPerReaction
		for index in 0 ..< cap {
			_ = ledger.record("👍", from: "old\(index)", forMessage: "old")
			_ = ledger.record("👍", from: "new\(index)", forMessage: "new")
		}
		ledger.carry(from: "old", to: "new")
		let merged = try #require(ledger.reactions(forMessage: "new")?["👍"])
		#expect(merged.count == cap)
		#expect(merged.first == "old0")
		#expect(merged.last == "old\(cap - 1)")
	}

	@Test("Carrying from an unknown or identical identifier changes nothing")
	func carryNoOps() {
		var ledger = ledger([.init("👍", "alice", "known")])
		let before = ledger.all
		ledger.carry(from: "missing", to: "known")
		ledger.carry(from: "known", to: "known")
		ledger.carry(from: "known", to: "")
		#expect(ledger.all == before)
		#expect(ledger.reactions(forMessage: "missing") == nil)
	}

	@Test("A message records at most the per-message number of distinct reactions")
	func distinctReactionCap() {
		var ledger = TranscriptReactionLedger()
		let cap = MessageReactions.maximumReactionsPerMessage
		for index in 0 ..< cap + 10 {
			let recorded = ledger.record("r\(index)", from: "alice", forMessage: "m")
			#expect((recorded != nil) == (index < cap))
		}
		#expect(ledger.reactions(forMessage: "m")?.count == cap)
	}

	@Test("A reaction already recorded still gains reactors once the message is at the cap")
	func existingReactionGainsReactorsAtCap() {
		var ledger = TranscriptReactionLedger()
		for index in 0 ..< MessageReactions.maximumReactionsPerMessage {
			_ = ledger.record("r\(index)", from: "alice", forMessage: "m")
		}
		let recorded = ledger.record("r0", from: "bob", forMessage: "m")
		#expect(recorded?["r0"] == ["alice", "bob"])
		#expect(ledger.reactions(forMessage: "m")?.count == MessageReactions.maximumReactionsPerMessage)
	}

	@Test("One message at the cap does not limit another")
	func capIsPerMessage() {
		var ledger = TranscriptReactionLedger()
		for index in 0 ..< MessageReactions.maximumReactionsPerMessage + 1 {
			_ = ledger.record("r\(index)", from: "alice", forMessage: "full")
		}
		#expect(ledger.record("fresh", from: "alice", forMessage: "other") == ["fresh": ["alice"]])
	}

	@Test("Carrying onto an identifier with reactions never exceeds the per-message cap and keeps what it had")
	func carryRespectsMessageCap() throws {
		var ledger = TranscriptReactionLedger()
		let cap = MessageReactions.maximumReactionsPerMessage
		for index in 0 ..< cap {
			_ = ledger.record("old\(index)", from: "alice", forMessage: "old")
		}
		for index in 0 ..< cap / 2 {
			_ = ledger.record("new\(index)", from: "bob", forMessage: "new")
		}
		ledger.carry(from: "old", to: "new")
		let merged = try #require(ledger.reactions(forMessage: "new"))
		#expect(merged.count == cap)
		for index in 0 ..< cap / 2 {
			#expect(merged["new\(index)"] == ["bob"])
		}
	}

	@Test("Withdrawing takes one person off a reaction, whatever the casing, and leaves the others")
	func withdrawRemovesOnePerson() {
		var ledger = ledger([.init("👍", "Alice[1]", "m"), .init("👍", "bob", "m"), .init("🎉", "Alice[1]", "m")])
		#expect(ledger.withdraw("👍", from: "alice{1}", forMessage: "m") == ["👍": ["bob"], "🎉": ["Alice[1]"]])
	}

	@Test("A reaction nobody is left on goes, and the message is still known to have none")
	func withdrawingTheLastPersonRemovesTheReaction() {
		var ledger = ledger([.init("👍", "alice", "m")])
		#expect(ledger.withdraw("👍", from: "alice", forMessage: "m")?.isEmpty == true)
		#expect(ledger.reactions(forMessage: "m")?.isEmpty == true)
	}

	@Test("Withdrawing what is not recorded changes nothing, and repeating a withdrawal neither")
	func withdrawIsIdempotent() {
		var ledger = ledger([.init("👍", "alice", "m"), .init("👍", "bob", "m")])
		#expect(ledger.withdraw("🎉", from: "alice", forMessage: "m") == nil)
		#expect(ledger.withdraw("👍", from: "carol", forMessage: "m") == nil)
		#expect(ledger.withdraw("👍", from: "alice", forMessage: "other") == nil)
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["alice", "bob"]])

		#expect(ledger.withdraw("👍", from: "alice", forMessage: "m") != nil)
		#expect(ledger.withdraw("👍", from: "alice", forMessage: "m") == nil)
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["bob"]])
	}

	@Test("One person in two casings counts once")
	func recordFoldsNicknames() {
		var ledger = ledger([.init("👍", "bob", "m")])
		#expect(ledger.record("👍", from: "BOB", forMessage: "m") == ["👍": ["bob"]])
	}

	@Test("Stored people come before the ones who reacted since, each once")
	func adoptPutsStoredPeopleFirst() {
		var ledger = ledger([.init("👍", "bob", "m")])
		#expect(ledger.adopt(["👍": ["alice", "bob"]], forMessage: "m") == ["👍": ["alice", "bob"]])
		#expect(ledger.withdraw("👍", from: "alice", forMessage: "m") == ["👍": ["bob"]])
	}

	@Test("A stored line does not bring back a reaction taken back before or after it was read")
	func adoptKeepsWithdrawals() {
		var ledger = TranscriptReactionLedger()
		_ = ledger.withdraw("👍", from: "Alice", forMessage: "m")
		let stored: ReactionsByEmoji = ["👍": ["alice"], "🎉": ["alice", "bob"]]
		#expect(ledger.adopt(stored, forMessage: "m") == ["🎉": ["alice", "bob"]])

		_ = ledger.withdraw("🎉", from: "bob", forMessage: "m")
		#expect(ledger.adopt(stored, forMessage: "m") == ["🎉": ["alice"]])
	}

	@Test("Reacting again after taking it back counts again")
	func recordEndsAWithdrawal() {
		var ledger = ledger([.init("👍", "alice", "m")])
		_ = ledger.withdraw("👍", from: "alice", forMessage: "m")
		#expect(ledger.record("👍", from: "alice", forMessage: "m") == ["👍": ["alice"]])
		#expect(ledger.adopt(["👍": ["alice"]], forMessage: "m") == ["👍": ["alice"]])
	}

	@Test("Adopting a stored line keeps both caps")
	func adoptRespectsCaps() {
		var ledger = TranscriptReactionLedger()
		let people = (0 ... MessageReactions.maximumReactorsPerReaction).map { "n\($0)" }
		let stored = Dictionary(uniqueKeysWithValues: (0 ... MessageReactions.maximumReactionsPerMessage).map {
			("r\($0)", people)
		})
		let adopted = ledger.adopt(stored, forMessage: "m")
		#expect(adopted.count == MessageReactions.maximumReactionsPerMessage)
		#expect(adopted.values.allSatisfy { $0.count == MessageReactions.maximumReactorsPerReaction })
	}

	@Test("Carrying follows what was taken back, and the new identifier wins")
	func carryFollowsWithdrawals() {
		var ledger = ledger([.init("👍", "alice", "old"), .init("👍", "bob", "old"), .init("🎉", "carol", "new")])
		_ = ledger.withdraw("🎉", from: "carol", forMessage: "old")
		_ = ledger.withdraw("❤️", from: "dave", forMessage: "old")
		_ = ledger.withdraw("👍", from: "alice", forMessage: "new")
		ledger.carry(from: "old", to: "new")
		#expect(ledger.reactions(forMessage: "new") == ["👍": ["bob"], "🎉": ["carol"]])
		#expect(ledger.adopt(["❤️": ["dave"]], forMessage: "new") == ["👍": ["bob"], "🎉": ["carol"]])
	}

	private func rename(_ nickname: String, to newNickname: String, at date: Date = Date()) -> ReactionUpdate {
		ReactionUpdate(action: .renamed(to: newNickname), nickname: nickname, date: date)
	}

	@Test("A new nickname takes the place of the old one on every message, and an old line does not bring that back")
	func renameKeepsTheReaction() {
		var ledger = ledger([
			.init("👍", "alice", "m"), .init("👍", "bob", "m"), .init("🎉", "ALICE", "n"), .init("👍", "bob", "o"),
		])
		#expect(Set(ledger.rename(rename("Alice", to: "alicia"))) == ["m", "n"])
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["alicia", "bob"]])
		#expect(ledger.adopt(["🎉": ["alice"]], forMessage: "n") == ["🎉": ["alicia"]])
	}

	@Test("Somebody who takes the name of another who reacted is counted once, and a new casing is shown")
	func renameOntoAnotherReactor() {
		var ledger = ledger([.init("👍", "alice", "m"), .init("👍", "bob", "m")])
		_ = ledger.rename(rename("bob", to: "BOB"))
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["alice", "BOB"]])
		_ = ledger.rename(rename("alice", to: "bob"))
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["BOB"]])
	}

	@Test("An old change that history repeats does not undo a later one, and a new one it brings counts")
	func replayedChangesFollowTheirTime() {
		let start = Date(timeIntervalSince1970: 1_700_000_000)
		var ledger = TranscriptReactionLedger()
		_ = ledger.record("👍", from: "alice", forMessage: "m", at: start)
		_ = ledger.withdraw("👍", from: "alice", forMessage: "m", at: start + 10)
		#expect(ledger.record("👍", from: "alice", forMessage: "m", at: start, isReplayed: true) == nil)
		#expect(ledger.reactions(forMessage: "m")?.isEmpty == true)

		#expect(ledger.record("👍", from: "alice", forMessage: "m", at: start + 20, isReplayed: true) == ["👍": ["alice"]])
		#expect(ledger.withdraw("👍", from: "alice", forMessage: "m", at: start + 10, isReplayed: true) == nil)
		#expect(ledger.reactions(forMessage: "m") == ["👍": ["alice"]])
	}

	@Test("Where the stored line and the ledger disagree, the later change wins")
	func adoptFollowsTheLaterChange() {
		let start = Date(timeIntervalSince1970: 1_700_000_000)
		var ledger = TranscriptReactionLedger()
		_ = ledger.withdraw("👍", from: "alice", forMessage: "m", at: start)
		_ = ledger.record("🎉", from: "bob", forMessage: "m", at: start)
		let adopted = ledger.adopt(
			["👍": ["alice"]], changeDates: ["👍": ["alice": start + 1], "🎉": ["bob": start + 1]], forMessage: "m"
		)
		#expect(adopted == ["👍": ["alice"]])
	}

	@Test("What is remembered about withdrawals is bounded, and the reaction itself still goes")
	func changeDatesAreBounded() {
		var reactions = MessageReactions()
		for index in 0 ..< MessageReactions.maximumChangeDates + 5 {
			_ = reactions.apply(ReactionUpdate(action: .reaction(.withdrawn("👍")), nickname: "n\(index)"))
		}
		#expect(reactions.changeDates.values.reduce(0) { $0 + $1.count } == MessageReactions.maximumChangeDates)
		_ = reactions.apply(ReactionUpdate(action: .reaction(.added("🎉")), nickname: "late"))
		#expect(reactions.people == ["🎉": ["late"]])
		_ = reactions.apply(ReactionUpdate(action: .reaction(.withdrawn("🎉")), nickname: "late"))
		#expect(reactions.people.isEmpty)
	}
}
