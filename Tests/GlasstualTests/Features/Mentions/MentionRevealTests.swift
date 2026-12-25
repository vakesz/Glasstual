// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Mention reveal", .timeLimit(.minutes(1)))
struct MentionRevealTests {
	@Test("A mention in a conversation that was never on screen selects it and shows the message")
	func revealMakesTheTranscript() async {
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let conversation = Conversation(config: ConversationConfig(name: "#highlights"))
		conversation.associatedSession = session
		session.conversationList = [conversation]
		let chatSession = fixture.chatSession
		chatSession.sessions = [session]

		let window = MainWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		window.order(.below, relativeTo: 0)
		window.sidebar.chatSessionSource = { chatSession }
		window.sidebar.filterText = ""
		let history = ScriptedHistory()
		let controller = TranscriptController(
			item: conversation, in: window, historySource: .eager(fetchPage: history.fetch)
		)
		conversation.presentation = controller
		defer {
			controller.tearDown(.preservingRemoval)
			session.stopAllTimers()
			window.close()
		}

		let line = MentionsFixture.line("alice: ping", messageIdentifier: "mention-1", at: 1_700_000_000)
		let mention = MentionRecord(line: line, in: conversation, on: session)
		let stored = line.scrollbackEntry(forView: conversation.uniqueIdentifier)
		history.respond { request in
			if case .messageWindow = request.kind {
				return .page([stored])
			}
			return .page([])
		}
		#expect(controller.backingView == nil)

		#expect(await MentionReveal.show(mention, of: chatSession, in: window) == .shown)
		#expect(window.selectedItem === conversation)
		#expect(controller.backingView?.firstDisplayedLineNumber(forMessageIdentifier: "mention-1") != nil)

		let unknown = MentionRecord(line: MentionsFixture.line("lost"), in: conversation, on: session)
		#expect(await MentionReveal.show(unknown, of: chatSession, in: window) == .messageMissing)
	}

	@Test("A mention without a server identifier is found in the stored history by its line")
	func revealFindsTheStoredLine() async throws {
		let directory = try ScrollbackFixture.makeDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ScrollbackStore(filenameSetting: ScrollbackFilenameFixture.unique().store)
		let storage = ScrollbackSession(store: store, databaseDirectory: { directory.path }, reportFailure: {
			Issue.record(Comment(rawValue: $0))
		})
		let scrollback = Scrollback(session: storage)
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let conversation = Conversation(config: ConversationConfig(name: "#highlights"))
		conversation.associatedSession = session
		session.conversationList = [conversation]
		let chatSession = fixture.chatSession
		chatSession.sessions = [session]
		let window = MainWindow(
			contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		window.order(.below, relativeTo: 0)
		window.sidebar.chatSessionSource = { chatSession }
		window.sidebar.filterText = ""

		let line = MentionsFixture.line("alice: ping", at: 1_700_000_000)
		scrollback.writeNewEntry(line.scrollbackEntry(forView: conversation.uniqueIdentifier), for: line)
		let controller = TranscriptController(
			item: conversation, in: window, scrollback: scrollback,
			historySource: .eager(reloadsScrollbackOnLaunch: false) { await storage.fetchOutcome($0) }
		)
		conversation.presentation = controller
		defer {
			controller.tearDown(.preservingRemoval)
			session.stopAllTimers()
			window.close()
		}
		let mention = MentionRecord(line: line, in: conversation, on: session)

		#expect(await MentionReveal.show(mention, of: chatSession, in: window) == .shown)
		#expect(controller.backingView?.containsLine(identifier: line.uniqueIdentifier) == true)
		#expect(await storage.prepareForTermination() == .saved)
	}

	@Test("A mention's conversation is found by its identifier, then by its name, on its own server only")
	func conversationLookup() throws {
		let fixture = ChatEnvironmentFixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		fixture.chatSession.sessions = [session]
		let conversation = try #require(session.findConversationOrCreate("alice"))

		func found(server: String, conversation: String, named name: String) -> Conversation? {
			MentionReveal.conversation(
				of: MentionsFixture.record("hello", server: server, conversation: conversation, named: name),
				in: fixture.chatSession
			)
		}

		let server = session.uniqueIdentifier
		#expect(found(server: server, conversation: conversation.uniqueIdentifier, named: "renamed") === conversation)
		#expect(found(server: server, conversation: "earlier", named: "Alice") === conversation)
		#expect(found(server: server, conversation: "earlier", named: "bob") == nil)
		#expect(found(server: "removed", conversation: conversation.uniqueIdentifier, named: "alice") == nil)
	}

	@Test("Without its server the mention has no conversation to open")
	func missingServer() async {
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		let mention = MentionsFixture.record("hello", server: "removed")

		#expect(await MentionReveal.show(mention, of: ChatEnvironmentFixture().chatSession, in: window) == .conversationMissing)
	}
}
