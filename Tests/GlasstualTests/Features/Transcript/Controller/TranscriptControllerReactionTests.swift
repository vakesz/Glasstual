// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// A reaction arrives for a line that is already drawn, so recording it is only
/// half the job: the transcript has to be told, or the reaction stays invisible
/// until the view is cleared and history reloaded.
@MainActor
@Suite("Live message reactions", .serialized)
struct TranscriptControllerReactionTests {
	@Test("A reaction to a line already on screen is drawn without a history reload")
	func reactionReachesTheTranscript() async throws {
		/* The transcript only draws live lines once the initial history load has
		 finished; loading it lazily waits for a visible view, which a headless
		 window never becomes. */
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let scrollback = TestAppServices.host.scrollback
		let controller = TranscriptController(
			item: session, in: window, historySource: .eager { await scrollback.fetchOutcome($0) }
		)
		session.presentation = controller
		let transcriptView = controller.ensureBackingView()
		transcriptView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
		window.contentView = transcriptView
		await controller.drainRenderJobs()

		var line = ChatLine()
		line.messageBody = "shipping it"
		line.lineType = .privateMessage
		line.nickname = "alice"
		line.messageIdentifier = "msg-\(UUID().uuidString)"
		controller.print(line)

		let transcript = transcriptView.textView
		await controller.drainRenderJobs()
		try #require(transcript.string.contains("shipping it"))

		try controller.noteReaction(
			"\u{1f44d}",
			fromNickname: "bob",
			toMessageIdentifier: #require(line.messageIdentifier)
		)
		await controller.drainRenderJobs()

		#expect(visibleTranscriptText(transcript.attributedString()).contains("\u{1f44d}\u{00A0}1"))
	}

	@Test("A reaction recorded before a reload is drawn after it, once")
	func reactionSurvivesAReload() async {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		var line = ChatLine()
		line.messageBody = "shipping it"
		line.lineType = .privateMessage
		line.nickname = "alice"
		line.messageIdentifier = "stored-message"
		line.reactions = ["\u{1f44d}": ["carol"]]
		let entry = line.scrollbackEntry(forView: session.uniqueIdentifier)
		let controller = TranscriptController(
			item: session, in: window, historySource: .eager { _ in .page([entry]) }
		)
		session.presentation = controller
		defer { controller.tearDown(.permanentRemoval) }
		let view = controller.ensureBackingView()
		await controller.drainRenderJobs()
		#expect(view.displayedLines.first?.reactions == ["\u{1f44d}": ["carol"]])

		controller.noteReaction("\u{1f44d}", fromNickname: "bob", toMessageIdentifier: "stored-message")
		await controller.drainRenderJobs()
		controller.history.reload()
		await controller.drainRenderJobs()

		#expect(view.displayedLines.count == 1)
		#expect(view.displayedLines.first?.reactions == ["\u{1f44d}": ["carol", "bob"]])
	}

	@Test("A reaction to a message the server deleted is not recorded")
	func redactedMessageTakesNoReactions() {
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let controller = TranscriptController(
			item: ServerSession(config: ServerConfig()),
			in: window
		)
		controller.redactions.record("gone")

		controller.noteReaction("\u{1f44d}", fromNickname: "bob", toMessageIdentifier: "gone")

		#expect(controller.reactions.reactions(forMessage: "gone") == nil)
	}

	/// A transcript showing one stored message that carol and dave reacted to.
	private func withStoredReactions(
		_ body: (TranscriptController, TranscriptView) async throws -> Void
	) async rethrows {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		var line = ChatLine()
		line.messageBody = "shipping it"
		line.lineType = .privateMessage
		line.nickname = "alice"
		line.messageIdentifier = "stored-message"
		line.reactions = ["\u{1f44d}": ["carol", "dave"]]
		let entry = line.scrollbackEntry(forView: session.uniqueIdentifier)
		let controller = TranscriptController(
			item: session, in: window, historySource: .eager { _ in .page([entry]) }
		)
		session.presentation = controller
		defer { controller.tearDown(.permanentRemoval) }
		let view = controller.ensureBackingView()
		await controller.drainRenderJobs()
		try await body(controller, view)
	}

	@Test("A withdrawal takes a stored person off the row, and a reload does not bring them back")
	func withdrawalOfAStoredReaction() async {
		await withStoredReactions { controller, view in
			controller.noteReactionWithdrawal("\u{1f44d}", fromNickname: "Carol", toMessageIdentifier: "stored-message")
			await controller.drainRenderJobs()
			#expect(view.displayedLines.first?.reactions == ["\u{1f44d}": ["dave"]])

			controller.history.reload()
			await controller.drainRenderJobs()
			#expect(view.displayedLines.first?.reactions == ["\u{1f44d}": ["dave"]])
		}
	}

	@Test("The reader's own reactions are the ones left under their nickname")
	func ownReactions() async throws {
		try await withStoredReactions { controller, _ in
			let session = try #require(controller.associatedSession)
			#expect(controller.ownReactions(toMessage: "stored-message").isEmpty)

			controller.noteReaction("\u{1f389}", fromNickname: session.userNickname, toMessageIdentifier: "stored-message")
			#expect(controller.ownReactions(toMessage: "stored-message") == ["\u{1f389}"])
		}
	}

	@Test("The chip goes with the last person on it")
	func emptyChipGoes() async {
		await withStoredReactions { controller, view in
			#expect(view.textView.string.contains("\u{1f44d}"))
			for nickname in ["carol", "dave"] {
				controller.noteReactionWithdrawal(
					"\u{1f44d}", fromNickname: nickname, toMessageIdentifier: "stored-message"
				)
			}
			await controller.drainRenderJobs()
			#expect(view.textView.string.contains("\u{1f44d}") == false)
		}
	}

	@Test("A withdrawal that arrives while the history loads is applied to the stored line")
	func withdrawalDuringTheReplay() async {
		await withStoredReactions { controller, view in
			controller.history.reload()
			controller.noteReactionWithdrawal("\u{1f44d}", fromNickname: "dave", toMessageIdentifier: "stored-message")
			await controller.drainRenderJobs()
			#expect(view.displayedLines.first?.reactions == ["\u{1f44d}": ["carol"]])
		}
	}

	@Test("A withdrawal for a message the transcript does not hold is not kept")
	func withdrawalForAnUnknownMessage() async {
		await withStoredReactions { controller, _ in
			controller.noteReactionWithdrawal("\u{1f44d}", fromNickname: "carol", toMessageIdentifier: "elsewhere")
			#expect(controller.reactions.reactions(forMessage: "elsewhere") == nil)
		}
	}

	@Test("Clicking a chip withdraws the reader's own reaction and joins anyone else's", arguments: [true, false])
	func chipClick(includesReader: Bool) {
		var joined: [String?] = []
		var withdrawn: [TranscriptReactionTarget] = []
		var sink = TranscriptCommandSink()
		sink.react = { joined.append($0.emoji) }
		sink.withdrawReaction = { withdrawn.append($0) }
		let target = TranscriptReactionTarget(messageIdentifier: "m", emoji: "\u{1f44d}", includesReader: includesReader)
		let commands = TranscriptCommands(
			sink: sink, settings: TestAppServices.host.transcriptSettings, prompts: TestAppServices.host.prompts
		)

		commands.reactionChipClicked(target)

		#expect(withdrawn == (includesReader ? [target] : []))
		#expect(joined == (includesReader ? [] : ["\u{1f44d}"]))
	}
}
