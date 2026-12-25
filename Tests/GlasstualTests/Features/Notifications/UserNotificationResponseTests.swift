// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What becomes of an answer given in a notification, which may be long after
/// the notification arrived.
@MainActor
@Suite("Notification responses", .serialized)
struct UserNotificationResponseTests {
	private let fixture = ChatEnvironmentFixture()

	/// A joined channel on a connection that is logged in, and what a
	/// notification about it carries.
	private struct JoinedChannel {
		let session: ServerSession
		let channel: Conversation
		let payload: UserNotificationPayload
	}

	private func joinedChannel() throws -> JoinedChannel {
		let session = fixture.chatSession.createSession(with: ServerConfig(connectionName: "Responses"))
		session.isLoggedIn = true
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		channel.status = .joined
		let payload = UserNotificationPayload(
			sessionIdentifier: session.uniqueIdentifier,
			conversationIdentifier: channel.uniqueIdentifier,
			messageIdentifier: "abc"
		)
		return JoinedChannel(session: session, channel: channel, payload: payload)
	}

	private func reply(_ text: String, to payload: UserNotificationPayload) -> UserNotificationController.Reply? {
		UserNotificationController.reply(text, to: payload, in: fixture.chatSession)
	}

	@Test("A reply to a joined channel is sent, answering the message")
	func replyIsSent() throws {
		let joined = try joinedChannel()
		let (channel, payload) = (joined.channel, joined.payload)

		guard case let .send(text, conversation, identifier) = reply(" /quit ", to: payload) else {
			Issue.record("The reply was not sent")
			return
		}
		#expect(text == "/quit")
		#expect(conversation === channel)
		#expect(identifier == "abc")
	}

	@Test("A blank reply is nothing to send or keep")
	func blankReplyIsNothing() throws {
		let payload = try joinedChannel().payload

		#expect(reply(" \n ", to: payload) == nil)
	}

	private func isDraft(_ reply: UserNotificationController.Reply?, in conversation: Conversation) -> Bool {
		guard case let .draft(_, destination) = reply else { return false }
		return destination === conversation
	}

	@Test("A reply while the server is offline waits in the conversation")
	func offlineReplyIsKept() throws {
		let joined = try joinedChannel()
		let (session, channel, payload) = (joined.session, joined.channel, joined.payload)
		session.isLoggedIn = false

		#expect(isDraft(reply("hello", to: payload), in: channel))
	}

	@Test("A reply to a parted channel waits in it")
	func partedReplyIsKept() throws {
		let joined = try joinedChannel()
		let (channel, payload) = (joined.channel, joined.payload)
		channel.status = .parted

		#expect(isDraft(reply("hello", to: payload), in: channel))
	}

	@Test("A reply too long to send unasked waits in the conversation")
	func longReplyIsKept() throws {
		let joined = try joinedChannel()
		let (channel, payload) = (joined.channel, joined.payload)

		#expect(isDraft(reply(String(repeating: "a\n", count: 9), to: payload), in: channel))
	}

	@Test("A reply to a direct chat that is not connected waits in it, whatever the server does")
	func disconnectedDirectChatReplyIsKept() throws {
		let session = try joinedChannel().session
		let chat = try #require(session.findConversationOrCreate("=alice", as: .directChat))
		let payload = UserNotificationPayload(
			sessionIdentifier: session.uniqueIdentifier, conversationIdentifier: chat.uniqueIdentifier
		)

		#expect(isDraft(reply("hello", to: payload), in: chat))
	}

	@Test("A reply whose conversation or connection is gone is handed back")
	func replyWithoutAConversationIsNotDropped() throws {
		let joined = try joinedChannel()
		let (channel, payload) = (joined.channel, joined.payload)
		fixture.chatSession.destroyConversation(channel)

		for answered in [payload, UserNotificationPayload(sessionIdentifier: "gone", directNickname: "alice")] {
			guard case let .undeliverable(text) = reply("hello", to: answered) else {
				Issue.record("The reply went somewhere")
				continue
			}
			#expect(text == "hello")
		}
		guard case .undeliverable = UserNotificationController.reply("hello", to: payload, in: nil) else {
			Issue.record("The reply was lost before the session existed")
			return
		}
	}

	@Test("A sent reply that opens with a slash reaches the channel as written")
	func slashIsSentAsText() throws {
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.markAsLoggedIn()
		session.setConnectionTransportForTesting(.connected)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		channel.status = .joined

		UserNotificationController.send("/quit now", to: channel, answering: nil)

		#expect(session.sentLines.contains("PRIVMSG #glasstual :/quit now"))
	}

	@Test("A slash that would open a line of a draft is doubled, so that sending it is not a command")
	func slashInADraftIsEscaped() {
		#expect(UserNotificationController.draftText(for: "/quit\nand /part\n//x", startsLine: true)
			== "//quit\nand /part\n///x")
		#expect(UserNotificationController.draftText(for: "/quit\n/part", startsLine: false) == "/quit\n//part")
	}

	@Test("Join takes the channel the payload names, when it is one channel")
	func invitationNamesOneChannel() throws {
		let session = try joinedChannel().session
		func channel(_ name: String?) -> String? {
			UserNotificationController.invitation(
				of: UserNotificationPayload(sessionIdentifier: session.uniqueIdentifier, invitedChannel: name),
				in: fixture.chatSession
			)?.channel
		}

		#expect(channel("#swift") == "#swift")
		for name in [nil, "", "0", "swift", "#a,#b", "#a key", "#a\u{7}"] {
			#expect(channel(name) == nil, "\(name ?? "nil")")
		}
	}

	@Test("Muting from a notification leaves the level alone and never ends a longer mute")
	func muteForOneHour() throws {
		let channel = try joinedChannel().channel
		let now = Date.now
		channel.setNotifications(ConversationNotifications(level: .allMessages, mute: .off))

		UserNotificationController.muteForOneHour(channel, from: now)
		#expect(channel.config.notifications.level == .allMessages)
		#expect(channel.config.notifications.mute == .until(now.addingTimeInterval(3600)))

		for longer: NotificationMute in [.untilTurnedOff, .until(now.addingTimeInterval(7200))] {
			channel.setNotifications(ConversationNotifications(level: nil, mute: longer))
			UserNotificationController.muteForOneHour(channel, from: now)
			#expect(channel.config.notifications.mute == longer)
		}
	}

	@Test("The payload keeps its new fields, drops overlong ones, and reads without them")
	func payloadFields() {
		let payload = UserNotificationPayload(
			sessionIdentifier: "s", messageIdentifier: "abc", invitedChannel: "#swift"
		)
		#expect(UserNotificationPayload(userInfo: payload.userInfo.propertyListObject) == payload)

		let old = UserNotificationPayload(userInfo: [UserNotificationPayload.sessionIdentifierKey: "s"])
		#expect(old.messageIdentifier == nil)
		#expect(old.invitedChannel == nil)

		let long = UserNotificationPayload(userInfo: [
			"messageIdentifier": String(repeating: "a", count: 513),
			"invitedChannel": "#" + String(repeating: "a", count: 256),
		])
		#expect(long.messageIdentifier == nil)
		#expect(long.invitedChannel == nil)
	}

	@Test("An invitation offers its channel only when joining on invite has not taken it", arguments: [true, false])
	func invitationPayload(autojoins: Bool) throws {
		var settings = ChatSettings()
		settings.notifyAboutMentions = true
		settings.autojoinOnInvite = autojoins
		let fixture = ChatEnvironmentFixture(settings: settings)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let message = try #require(Message(
			line: ":alice!a@host INVITE \(session.userNickname) #swift", on: session
		))

		session.receiveInvite(message)

		let posted = try #require(fixture.notifications.posted.first)
		#expect(posted.payload.invitedChannel == (autojoins ? nil : "#swift"))
	}

	@Test("Only a channel message everybody saw can be answered in the channel")
	func replyAudiences() throws {
		var settings = ChatSettings()
		settings.notifyAboutMentions = true
		let fixture = ChatEnvironmentFixture(settings: settings)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		for reachedOnlySome in [false, true] {
			session.notifyEvent(
				.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi",
				messageIdentifier: "abc", reachedOnlySome: reachedOnlySome
			)
		}

		#expect(fixture.notifications.posted.map(\.replyAudience) == [.channel, .nobody])
		#expect(fixture.notifications.posted.first?.payload.messageIdentifier == "abc")
	}
}
