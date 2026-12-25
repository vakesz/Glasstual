// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Reactions are kept with the stored line they answer, and so is the news that
/// somebody took theirs back.
@MainActor
@Suite("Scrollback reactions", .timeLimit(.minutes(1)))
struct ScrollbackReactionTests {
	/// One database, and the history over it as one launch has it.
	private struct Launch {
		let history: Scrollback
		let session: ScrollbackSession
	}

	private static let start = Date(timeIntervalSince1970: 1_700_000_000)
	private let filename = ScrollbackFilenameFixture.unique()

	private func launch(in directory: URL) -> Launch {
		let session = ScrollbackSession(
			store: ScrollbackStore(filenameSetting: filename.store), databaseDirectory: { directory.path },
			reportFailure: { Issue.record(Comment(rawValue: $0)) }
		)
		return Launch(history: Scrollback(session: session), session: session)
	}

	private func withDirectory(_ body: (URL) async throws -> Void) async throws {
		let directory = try ScrollbackFixture.makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		try await body(directory)
	}

	private func line(_ body: String = "hello", identifier: String = "m") -> ChatLine {
		var line = ChatLine()
		line.messageBody = body
		line.nickname = "alice"
		line.lineType = .privateMessage
		line.messageIdentifier = identifier
		line.receivedAt = Self.start
		return line
	}

	private func update(
		_ change: ReactionChange, by nickname: String = "bob", after seconds: TimeInterval = 0, isReplayed: Bool = false
	) -> ReactionUpdate {
		ReactionUpdate(
			action: .reaction(change), nickname: nickname, date: Self.start + seconds, isReplayed: isReplayed
		)
	}

	private func write(_ line: ChatLine, to history: Scrollback) {
		history.writeNewEntry(line.scrollbackEntry(forView: "view"), for: line)
	}

	private func storedLine(in history: Scrollback) async throws -> ChatLine {
		let entries = await history.fetchOutcome(.newestEntries(forView: "view", fetchLimit: 10)).entries
		return try #require(entries.first.flatMap { ChatLine(entry: $0) })
	}

	@Test("A reaction and a withdrawal are still known after a relaunch, and old history does not undo either")
	func reactionsSurviveARelaunch() async throws {
		try await withDirectory { directory in
			let first = launch(in: directory)
			write(line(), to: first.history)
			first.history.updateReactions(update(.added("👍")), toMessage: "m", inView: "view")
			first.history.updateReactions(update(.added("🎉")), toMessage: "m", inView: "view")
			first.history.updateReactions(update(.withdrawn("🎉"), after: 5), toMessage: "m", inView: "view")
			await first.session.drain()
			#expect(await first.session.prepareForTermination() == .saved)

			let second = launch(in: directory)
			let secondLine = try await storedLine(in: second.history)
			#expect(secondLine.reactions == ["👍": ["bob"]])
			second.history.updateReactions(update(.added("🎉"), isReplayed: true), toMessage: "m", inView: "view")
			let stored = try await storedLine(in: second.history)
			#expect(stored.reactions == ["👍": ["bob"]])

			var ledger = TranscriptReactionLedger()
			_ = ledger.adopt(stored.reactions ?? [:], changeDates: stored.reactionChangeDates ?? [:], forMessage: "m")
			#expect(ledger.record("🎉", from: "bob", forMessage: "m", at: Self.start, isReplayed: true) == nil)
			#expect(await second.session.prepareForTermination() == .saved)
		}
	}

	@Test("A reaction to a message that is not stored yet is kept, and shown, once the message is")
	func earlyReactionWaits() async throws {
		try await withDirectory { directory in
			let launch = launch(in: directory)
			launch.history.updateReactions(update(.added("👍")), toMessage: "m", inView: "view")
			launch.history.updateReactions(update(.added("👍"), by: "carol"), toMessage: "m", inView: "view")
			launch.history.updateReactions(update(.withdrawn("👍"), after: 1), toMessage: "m", inView: "view")
			launch.history.updateReactions(update(.added("👍")), toMessage: "m", inView: "other")
			await launch.session.drain()

			#expect(launch.history.applyingPendingReactions(to: line(), inView: "view").reactions == ["👍": ["carol"]])
			#expect(launch.history.applyingPendingReactions(to: line(identifier: "n"), inView: "view").reactions == nil)
			write(line(), to: launch.history)
			let launchLine = try await storedLine(in: launch.history)
			#expect(launchLine.reactions == ["👍": ["carol"]])

			await launch.session.drain()
			#expect(launch.history.applyingPendingReactions(to: line(), inView: "view").reactions == nil)
			#expect(await launch.session.prepareForTermination() == .saved)
		}
	}

	@Test("A line that learns its message identifier takes the reactions that came first")
	func acknowledgedLineTakesReactions() async throws {
		try await withDirectory { directory in
			let launch = launch(in: directory)
			var sent = line()
			sent.messageIdentifier = nil
			write(sent, to: launch.history)
			launch.history.updateReactions(update(.added("👍")), toMessage: "m", inView: "view")
			sent.messageIdentifier = "m"
			launch.history.replaceEntry(sent.scrollbackEntry(forView: "view"), for: sent)

			let launchLine = try await storedLine(in: launch.history)
			#expect(launchLine.reactions == ["👍": ["bob"]])
			#expect(await launch.session.prepareForTermination() == .saved)
		}
	}

	@Test("A deleted message takes no reactions, whichever came first")
	func deletedMessageTakesNone() async throws {
		try await withDirectory { directory in
			let launch = launch(in: directory)
			launch.history.updateReactions(update(.added("👍")), toMessage: "m", inView: "view")
			launch.history.redactMessage(withIdentifier: "m", inView: "view")
			launch.history.updateReactions(update(.added("🎉")), toMessage: "m", inView: "view")
			await launch.session.drain()
			write(line("secret"), to: launch.history)
			await launch.session.drain()
			launch.history.updateReactions(update(.added("❤️")), toMessage: "m", inView: "view")

			let stored = try await storedLine(in: launch.history)
			#expect(stored.lineType == .redacted)
			#expect(stored.messageBody.isEmpty)
			#expect(stored.reactions == nil)
			#expect(await launch.session.prepareForTermination() == .saved)
		}
	}

	@Test("Past the limit, the change that has waited longest goes first")
	func waitingChangesAreBounded() {
		var pending = ScrollbackPendingReactions(limit: 2)
		let first = pending.add(update(.added("a")), to: "m")
		_ = pending.add(update(.added("b")), to: "m")
		_ = pending.add(update(.added("c")), to: "n")

		#expect(pending.count == 2)
		#expect(pending.changes(for: "m").map(\.update.action) == [.reaction(.added("b"))])
		pending.remove(first, for: "m")
		#expect(pending.count == 2)
		pending.removeAll(for: "m")
		#expect(pending.count == 1)
		#expect(pending.changes(for: "n").count == 1)
	}

	@Test("A new nickname and a reaction to a message that scrolled away reach the stored lines")
	func controllerKeepsWhatItIsTold() async throws {
		try await withDirectory { directory in
			let launch = launch(in: directory)
			let item = ServerSession(config: ServerConfig())
			let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
			let controller = TranscriptController(
				item: item, in: window, scrollback: launch.history, historySource: .eager()
			)
			item.presentation = controller
			defer { controller.tearDown(.preservingRemoval) }
			_ = controller.ensureBackingView()
			await controller.drainRenderJobs()
			controller.print(line())
			await controller.drainRenderJobs()

			controller.noteReaction("👍", fromNickname: "bob", toMessageIdentifier: "m")
			controller.noteReactorRenamed(ReactionUpdate(action: .renamed(to: "bobby"), nickname: "bob"))
			var elsewhere = line(identifier: "n")
			elsewhere.receivedAt = Self.start - 60
			launch.history.writeNewEntry(elsewhere.scrollbackEntry(forView: item.uniqueIdentifier), for: elsewhere)
			controller.noteReaction("🎉", fromNickname: "carol", toMessageIdentifier: "n")
			await controller.drainRenderJobs()

			#expect(controller.backingView?.displayedLines.first?.reactions == ["👍": ["bobby"]])
			#expect(controller.reactions.reactions(forMessage: "n") == nil)
			let stored = await launch.history
				.fetchOutcome(.newestEntries(forView: item.uniqueIdentifier, fetchLimit: 10)).entries
				.compactMap { ChatLine(entry: $0) }
			#expect(stored.map(\.reactions) == [["👍": ["bobby"]], ["🎉": ["carol"]]])
			#expect(await launch.session.prepareForTermination() == .saved)
		}
	}
}
