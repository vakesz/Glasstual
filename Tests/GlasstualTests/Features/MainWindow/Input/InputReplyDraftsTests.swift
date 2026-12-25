// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// A reply half-written in one conversation waits there, in both ways of
/// keeping input history, and its text is never seen or sent in another.
@MainActor
@Suite("Replies left behind", .serialized)
struct InputReplyDraftsTests {
	private final class Fixture {
		let session: TestServerSession
		let channel: Conversation
		let other: Conversation
		let window: MainWindow
		let field: InputField
		private let previousSetting = SettingsKeys.Input.historyIsPerSelection.storedValue

		init(historyIsPerSelection: Bool) throws {
			SettingsKeys.Input.historyIsPerSelection.value = historyIsPerSelection
			session = TestServerSession(
				configDictionary: ["nickname": "me", "username": "me"], nicknamePassword: nil
			)
			session.userNickname = "me"
			session.markAsLoggedIn()
			session.enableCapability(.messageTags)
			channel = try #require(session.findConversationOrCreate("#channel"))
			other = try #require(session.findConversationOrCreate("#other"))
			for conversation in [channel, other] {
				conversation.activate()
			}
			channel.addUser(session.findUserOrCreate("Alice"))
			let chat = session.fixture.chatSession
			chat.sessions = [session]
			window = MainWindow(
				contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
				styleMask: [.titled], backing: .buffered, defer: false
			)
			window.isReleasedWhenClosed = false
			window.sidebar.chatSessionSource = { chat }
			window.sidebar.rebuildNow()
			field = try #require(window.inputTextField)
			window.select(channel)
		}

		func beginPrivateDraft() {
			field.beginPrivateReply(to: "Alice", messageIdentifier: nil, excerpt: nil)
			field.stringValue = "between us"
		}

		func sentMessages() -> [String] {
			session.sentLines.compactMap { $0 as? String }.filter { $0.contains("PRIVMSG ") }
		}

		func close() {
			window.close()
			session.stopAllTimers()
			SettingsKeys.Input.historyIsPerSelection.storedValue = previousSetting
		}
	}

	@Test("Leaving empties the field, and returning brings back the recipient and the text", arguments: [false, true])
	func theDraftWaitsInItsConversation(historyIsPerSelection: Bool) throws {
		let fixture = try Fixture(historyIsPerSelection: historyIsPerSelection)
		defer { fixture.close() }
		fixture.beginPrivateDraft()

		fixture.window.select(fixture.other)
		#expect(fixture.field.stringValue.isEmpty)
		#expect(fixture.field.reply == nil)

		fixture.window.select(fixture.channel)
		#expect(fixture.field.stringValue == "between us")
		#expect(fixture.field.reply?.privateRecipient == "Alice")
	}

	@Test("What is sent elsewhere is public, and the waiting reply still goes to its recipient", arguments: [false, true])
	func eachMessageGoesWhereItWasWritten(historyIsPerSelection: Bool) async throws {
		let fixture = try Fixture(historyIsPerSelection: historyIsPerSelection)
		defer { fixture.close() }
		fixture.beginPrivateDraft()

		fixture.window.select(fixture.other)
		fixture.field.stringValue = "hello all"
		fixture.window.textEntered()
		try await Eventually.until("the public message") { fixture.sentMessages().count == 1 }
		let first = try #require(fixture.sentMessages().first)
		#expect(first.contains("PRIVMSG #other"))
		#expect(first.contains("hello all"))

		fixture.window.select(fixture.channel)
		fixture.window.textEntered()
		try await Eventually.until("the private reply") { fixture.sentMessages().count == 2 }
		let second = try #require(fixture.sentMessages().last)
		#expect(second.contains("PRIVMSG Alice"))
		#expect(second.contains("between us"))
		#expect(fixture.field.reply == nil)
	}

	@Test("Text carried into a conversation with a waiting reply is reached with Up")
	func carriedTextIsKeptInHistory() throws {
		let fixture = try Fixture(historyIsPerSelection: false)
		defer { fixture.close() }
		fixture.beginPrivateDraft()
		fixture.window.select(fixture.other)
		fixture.field.stringValue = "for the other channel"

		fixture.window.select(fixture.channel)

		#expect(fixture.field.stringValue == "between us")
		#expect(fixture.window.inputHistory.up(NSAttributedString(string: ""))?.string == "for the other channel")
	}

	@Test("A secret carried into a conversation with a waiting reply stays out of history")
	func carriedSecretIsNotKept() throws {
		let fixture = try Fixture(historyIsPerSelection: false)
		defer { fixture.close() }
		fixture.beginPrivateDraft()
		fixture.window.select(fixture.other)
		fixture.field.stringValue = "/pass hunter2"

		fixture.window.select(fixture.channel)

		#expect(fixture.window.inputHistory.up(NSAttributedString(string: "")) == nil)
	}

	@Test("A closed conversation takes its waiting reply with it", arguments: [false, true])
	func closedConversationsForgetTheirReplies(isOpenWhenClosed: Bool) throws {
		let fixture = try Fixture(historyIsPerSelection: false)
		defer { fixture.close() }
		fixture.beginPrivateDraft()
		if isOpenWhenClosed == false {
			fixture.window.select(fixture.other)
		}

		fixture.window.chatSession(
			fixture.session.fixture.chatSession, didRemoveConversation: fixture.channel, on: fixture.session
		)

		#expect(fixture.field.stringValue.isEmpty)
		#expect(fixture.field.reply == nil)
		#expect(fixture.window.inputDrafts.waitingDraft(in: fixture.channel.uniqueIdentifier) == nil)
	}
}
