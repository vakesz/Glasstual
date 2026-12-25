// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Chat session intent actions")
struct ChatSessionIntentActionsTests {
	private struct Fixture {
		let chatSession: ChatSession
		let session: TestServerSession
		let actions: ChatSessionIntentActions
		let openedLinks: LinkRecorder
	}

	private final class LinkRecorder {
		var links: [String] = []
	}

	private func makeFixture() throws -> Fixture {
		let fixture = ChatEnvironmentFixture(settings: ChatSettings())
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.isLoggedIn = true
		_ = try #require(session.findConversationOrCreate("#swift"))
		_ = try #require(session.findConversationOrCreate("alice", isDirect: true))
		let chatSession = ChatSession(environment: fixture.environment)
		chatSession.sessions = [session]
		let recorder = LinkRecorder()
		let actions = ChatSessionIntentActions(
			chatSession: { chatSession },
			openLink: { recorder.links.append($0) }
		)
		return Fixture(chatSession: chatSession, session: session, actions: actions, openedLinks: recorder)
	}

	@Test("Servers and conversations are reported as snapshots, without the console")
	func snapshots() throws {
		let fixture = try makeFixture()

		#expect(fixture.actions.servers().map(\.id) == [fixture.session.uniqueIdentifier])
		let conversations = fixture.actions.conversations()
		#expect(conversations.map(\.name).contains("#swift"))
		#expect(conversations.first { $0.name == "#swift" }?.kind == .channel)
		#expect(conversations.first { $0.name == "alice" }?.kind == .directMessage)
		#expect(conversations.allSatisfy { $0.serverID == fixture.session.uniqueIdentifier })
	}

	@Test("Opening a conversation hands a goto link to the application")
	func opensThroughALink() throws {
		let fixture = try makeFixture()
		let channel = try #require(fixture.session.findConversation("#swift"))

		try fixture.actions.openConversation(id: channel.uniqueIdentifier)

		#expect(fixture.openedLinks.links == ["glasstual://goto/" + channel.uniqueIdentifier])
	}

	@Test("An unknown conversation or server is an error, not a no-op")
	func unknownTargets() async throws {
		let fixture = try makeFixture()

		#expect(throws: IntentActionError.conversationNotFound) { try fixture.actions.openConversation(id: "nope") }
		#expect(throws: IntentActionError.serverNotFound) { try fixture.actions.connect(server: "nope") }
		#expect(throws: IntentActionError.serverNotFound) { try fixture.actions.disconnect(server: "nope") }
		await #expect(throws: IntentActionError.conversationNotFound) {
			try await fixture.actions.sendMessage("hi", toConversation: "nope")
		}
		await #expect(throws: IntentActionError.serverNotFound) {
			try await fixture.actions.joinChannel("#swift", onServer: "nope")
		}
	}

	@Test("Text is validated before anything else, and a disconnected server is refused")
	func validationAndReadiness() async throws {
		let fixture = try makeFixture()
		let channel = try #require(fixture.session.findConversation("#swift"))

		await #expect(throws: IntentActionError.emptyMessage) {
			try await fixture.actions.sendMessage("  ", toConversation: channel.uniqueIdentifier)
		}
		await #expect(throws: IntentActionError.invalidChannelName) {
			try await fixture.actions.joinChannel("two words", onServer: fixture.session.uniqueIdentifier)
		}

		fixture.session.isLoggedIn = false
		await #expect(throws: IntentActionError.notConnected) {
			try await fixture.actions.sendMessage("hi", toConversation: channel.uniqueIdentifier)
		}
	}

	@Test("A server waiting out the delay before it connects is waited for")
	func scheduledConnectionIsWaitedFor() async throws {
		let fixture = try makeFixture()
		let session = fixture.session
		let channel = try #require(session.findConversation("#swift"))
		session.isLoggedIn = false
		let (idle, _) = AsyncStream<Void>.makeStream()
		session.scheduled.connection = Task { for await _ in idle {} }
		defer { session.scheduled.connection?.cancel() }

		let sending = Task { try await fixture.actions.sendMessage("hi", toConversation: channel.uniqueIdentifier) }
		await Task.yield()
		#expect(session.sentLines.count == 0)
		session.isLoggedIn = true

		try await sending.value
	}

	@Test("A server without a name of its own is reported under the one its network announces")
	func unnamedServerUsesTheNetworkName() throws {
		let fixture = try makeFixture()
		fixture.session.config.connectionName = " "
		_ = fixture.session.supportInfo.processConfigurationData("NETWORK=Example :are supported by this server")
		let announced = try #require(fixture.session.networkName)

		#expect(announced.contains("Example"))
		#expect(fixture.actions.servers().map(\.name) == [announced])
		#expect(Set(fixture.actions.conversations().map(\.serverName)) == [announced])
	}

	/// A second server of the fixture's chat session, logged in or not.
	private func addServer(to fixture: Fixture, isLoggedIn: Bool) -> TestServerSession {
		let session = TestServerSession()
		session.isLoggedIn = isLoggedIn
		fixture.chatSession.sessions.append(session)
		return session
	}

	private func awayLines(_ session: TestServerSession) -> [String] {
		session.sentLines.compactMap { $0 as? String }.filter { $0.hasPrefix("AWAY") }
	}

	@Test("Away is set on the named server, or on every connected one, and ended again")
	func away() async throws {
		let fixture = try makeFixture()
		let other = addServer(to: fixture, isLoggedIn: true)
		let offline = addServer(to: fixture, isLoggedIn: false)

		try await fixture.actions.setAway("Lunch", onServer: other.uniqueIdentifier)
		#expect(awayLines(fixture.session).isEmpty)
		#expect(other.away.message == "Lunch")

		try await fixture.actions.setAway("", onServer: nil)
		#expect(fixture.session.away.message == String(localized: .IRC.beBackLater))
		#expect(awayLines(fixture.session).count == 1)
		#expect(awayLines(offline).isEmpty)

		try await fixture.actions.setPresent(onServer: nil)
		#expect(fixture.session.away.message == nil)
		#expect(other.away.message == nil)
		#expect(awayLines(offline).isEmpty)
	}

	@Test("Away fails with no server connected, and a message of two lines sends nothing")
	func awayRefusals() async throws {
		let fixture = try makeFixture()

		await #expect(throws: IntentActionError.awayMessageHasLineBreaks) {
			try await fixture.actions.setAway("out\nto lunch", onServer: nil)
		}
		#expect(awayLines(fixture.session).isEmpty)

		fixture.session.isLoggedIn = false
		await #expect(throws: IntentActionError.notConnected) {
			try await fixture.actions.setAway("Lunch", onServer: nil)
		}
		await #expect(throws: IntentActionError.serverNotFound) {
			try await fixture.actions.setPresent(onServer: "nope")
		}
	}

	@Test("An idle away ending leaves the away a shortcut set")
	func awayIsTheUsersOwn() async throws {
		let fixture = try makeFixture()
		fixture.session.applyAutoAway(owner: .idle, message: "Idle")

		try await fixture.actions.setAway("Lunch", onServer: nil)
		fixture.session.clearAutoAway()

		#expect(fixture.session.away.message == "Lunch")
	}

	@Test("Unread messages and mentions are counted in one conversation or all of them")
	func unreadCounts() throws {
		let fixture = try makeFixture()
		let channel = try #require(fixture.session.findConversation("#swift"))
		let direct = try #require(fixture.session.findConversation("alice"))
		channel.unreadCount = 5
		channel.nicknameHighlightCount = 2
		direct.unreadCount = 3

		#expect(try fixture.actions.unreadCount(.messages, in: nil) == 8)
		#expect(try fixture.actions.unreadCount(.mentions, in: nil) == 2)
		#expect(try fixture.actions.unreadCount(.messages, in: direct.uniqueIdentifier) == 3)
		#expect(throws: IntentActionError.conversationNotFound) {
			try fixture.actions.unreadCount(.messages, in: "nope")
		}
		#expect(throws: IntentActionError.conversationNotFound) {
			try fixture.actions.markAsRead(conversation: "nope")
		}
	}

	@Test("Marking as read tells the server only about a conversation with something unread")
	func markingAsRead() throws {
		let fixture = try makeFixture()
		let session = fixture.session
		session.enableCapability(.serverTime)
		session.enableCapability(.readMarker)
		let unread = try #require(session.findConversation("#swift"))
		let read = try #require(session.findConversation("alice"))
		let other = try #require(session.findConversationOrCreate("#other"))
		let scrollback = TestAppServices.host.scrollback
		for conversation in [unread, read, other] {
			var line = ChatLine()
			line.command = "privmsg"
			line.lineType = .privateMessage
			line.messageIdentifier = "line-\(conversation.name)"
			line.nickname = "peer"
			line.messageBody = "hello"
			line.receivedAt = Date(timeIntervalSince1970: 1_700_000_000)
			line.serverTimestamp = line.receivedAt
			scrollback.duplicates.indexChatLine(line, forView: conversation.uniqueIdentifier)
		}
		defer {
			for conversation in [unread, read, other] {
				scrollback.removeHistory(forView: conversation.uniqueIdentifier, forget: true)
			}
		}
		unread.unreadCount = 2
		other.unreadCount = 1

		try fixture.actions.markAsRead(conversation: read.uniqueIdentifier)
		#expect(session.readMarkers.pendingDates.isEmpty)

		try fixture.actions.markAsRead(conversation: unread.uniqueIdentifier)
		#expect(Set(session.readMarkers.pendingDates.keys) == [unread.uniqueIdentifier])
		#expect(other.unreadCount == 1)

		try fixture.actions.markAsRead(conversation: nil)
		#expect(Set(session.readMarkers.pendingDates.keys) == [unread.uniqueIdentifier, other.uniqueIdentifier])
		#expect(try fixture.actions.unreadCount(.messages, in: nil) == 0)
	}

	@Test("Nothing works before the chat session exists")
	func notReady() async {
		let actions = ChatSessionIntentActions(chatSession: { nil }, openLink: { _ in })

		#expect(actions.servers().isEmpty)
		#expect(actions.conversations().isEmpty)
		#expect(throws: IntentActionError.applicationNotReady) { try actions.connect(server: "x") }
		await #expect(throws: IntentActionError.applicationNotReady) {
			try await actions.sendMessage("hi", toConversation: "x")
		}
	}
}
