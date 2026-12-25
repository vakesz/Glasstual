// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/** A message that leaves the application leaves the list of mentions, in memory
 and in its file, whichever way it goes. */
@MainActor
@Suite("Forgetting mentions", .timeLimit(.minutes(1)))
struct MentionForgettingTests {
	private let files: MentionsFixture
	private let environment = ChatEnvironmentFixture()
	private let session: TestServerSession
	private let mentions: Mentions

	init() throws {
		files = try MentionsFixture()
		mentions = files.makeMentions()
		environment.environment.services.mentions = mentions
		session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me"], nicknamePassword: nil, fixture: environment
		)
		environment.chatSession.sessions = [session]
	}

	/// A conversation with one saved mention, and a mention in another one.
	private func mentionedConversation(_ name: String = "#chan") async throws -> Conversation {
		let conversation = try #require(session.findConversationOrCreate(name))
		let other = try #require(session.findConversationOrCreate("#other"))
		mentions.recordMention(MentionsFixture.line("gone", messageIdentifier: "msg-1", at: 200), in: conversation)
		mentions.recordMention(MentionsFixture.line("kept", messageIdentifier: "msg-2", at: 100), in: other)
		await mentions.flush()
		#expect(files.storedText() == ["gone", "kept"])
		return conversation
	}

	private func expectOnly(_ texts: [String]) async {
		#expect(mentions.records.map(\.text) == texts)
		await mentions.flush()
		#expect(files.storedText() == texts)
	}

	private func redact(_ line: String) throws {
		session.enableCapability([.messageTags, .messageRedaction])
		session.userNickname = "me"
		try session.receiveRedact(#require(Message(line: line, on: session)))
	}

	/// A controller for `conversation` that nothing has shown yet.
	private func makeController(for conversation: Conversation) -> TranscriptController {
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		let controller = TranscriptController(item: conversation, in: window, historySource: .eager())
		conversation.presentation = controller
		return controller
	}

	private func mention(_ body: String, messageIdentifier: String) -> ChatLine {
		var line = MentionsFixture.line(body, messageIdentifier: messageIdentifier)
		line.highlightKeywords = ["me"]
		return line
	}

	// MARK: - Messages

	@Test("A deleted message is forgotten when its transcript was never made")
	func redactionWithoutATranscript() async throws {
		_ = try await mentionedConversation()

		try redact(":alice!u@h REDACT #chan msg-1 :spam")

		await expectOnly(["kept"])
	}

	@Test("A deleted message is forgotten when its conversation is closed")
	func redactionInAClosedConversation() async throws {
		_ = try await mentionedConversation()
		let stored = MentionsFixture.record(
			"closed", messageIdentifier: "msg-3", server: session.uniqueIdentifier, named: "bob", at: 300
		)
		try await files.store([stored] + mentions.records)
		let relaunched = files.makeMentions()
		environment.environment.services.mentions = relaunched
		relaunched.start()
		#expect(session.findConversation("bob") == nil)

		try redact(":bob!u@h REDACT me msg-3")
		await relaunched.flush()

		#expect(relaunched.records.map(\.text) == ["gone", "kept"])
		#expect(files.storedText() == ["gone", "kept"])
	}

	@Test("A deletion the server does not support takes nothing")
	func redactionWithoutTheCapability() async throws {
		_ = try await mentionedConversation()

		try session.receiveRedact(#require(Message(line: ":alice!u@h REDACT #chan msg-1", on: session)))

		await expectOnly(["gone", "kept"])
	}

	@Test("A mention is listed once its line is rendered, and one deleted before that never is", arguments: [false, true])
	func redactionBeforeRendering(isDeleted: Bool) async throws {
		let conversation = try #require(session.findConversationOrCreate("#chan"))
		let controller = makeController(for: conversation)
		defer { controller.tearDown(.preservingRemoval) }
		_ = controller.ensureBackingView()
		await controller.drainRenderJobs()

		var isPrinted = false
		controller.print(mention("hello me", messageIdentifier: "msg-1")) { context in
			#expect(context.isHighlight)
			isPrinted = true
		}
		if isDeleted {
			try redact(":alice!u@h REDACT #chan msg-1")
		}
		await controller.drainRenderJobs()

		#expect(isPrinted)
		await expectOnly(isDeleted ? [] : ["hello me"])
	}

	// MARK: - Conversations, servers and history

	@Test("Deleting a conversation forgets its mentions, and moving it does not", arguments: [false, true])
	func conversationRemoval(preservingLocalData: Bool) async throws {
		let conversation = try await mentionedConversation()
		#expect(session.isConnected == false)

		environment.chatSession.destroyConversation(
			conversation, options: preservingLocalData ? [.preservesLocalData] : .default
		)

		await expectOnly(preservingLocalData ? ["gone", "kept"] : ["kept"])
	}

	@Test("Deleting a server forgets the mentions of all its conversations, closed ones too", arguments: [false, true])
	func serverRemoval(preservingLocalData: Bool) async throws {
		_ = try await mentionedConversation()
		let elsewhere = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: environment)
		try mentions.recordMention(
			MentionsFixture.line("elsewhere", at: 50), in: #require(elsewhere.findConversationOrCreate("#chan"))
		)

		environment.chatSession.destroySession(session, preservingLocalData: preservingLocalData)

		await expectOnly(preservingLocalData ? ["gone", "kept", "elsewhere"] : ["elsewhere"])
	}

	@Test("Clearing a conversation's history forgets its mentions, shown or not", arguments: [false, true])
	func clearedHistory(isShown: Bool) async throws {
		let conversation = try await mentionedConversation()
		let controller = makeController(for: conversation)
		defer { controller.tearDown(.preservingRemoval) }
		if isShown {
			_ = controller.ensureBackingView()
			await controller.drainRenderJobs()
		}

		controller.clear()

		await expectOnly(["kept"])
	}

	@Test("A mention still being rendered when the history is cleared is not listed")
	func clearedWhileRendering() async throws {
		let conversation = try #require(session.findConversationOrCreate("#chan"))
		let controller = makeController(for: conversation)
		defer { controller.tearDown(.preservingRemoval) }
		_ = controller.ensureBackingView()
		await controller.drainRenderJobs()

		controller.print(mention("hello me", messageIdentifier: "msg-1"), completionBlock: nil)
		controller.clear()
		await controller.drainRenderJobs()

		await expectOnly([])
	}

	// MARK: - The setting

	@Test("The reload the setting asks for reaches the list, and no other reload does")
	func settingReload() async throws {
		_ = try await mentionedConversation()
		let services = TestAppServices.host
		let performer = SettingsReloadPerformer(
			transcriptSettings: services.transcriptSettings,
			appearance: services.appearance,
			theme: services.theme,
			mentions: { [mentions] in mentions },
			chatSession: { nil }
		)
		files.isKept = false

		performer.perform(.dockIconBadges)
		#expect(mentions.records.count == 2)
		performer.perform(.highlightLogging)

		#expect(mentions.records.isEmpty)
		await mentions.flush()
		#expect(try files.files().isEmpty)
	}
}
