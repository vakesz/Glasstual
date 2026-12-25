// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The connection's notification path against a recorded presenter: the seam is
/// what makes it checkable at all, because nothing here asks the system for
/// permission to post or bounces a Dock icon.
@MainActor
@Suite("Session notifications")
struct SessionNotificationTests {
	private func fixture(notifiesAboutMentions: Bool = true, soundIsMuted: Bool = false)
		-> ChatEnvironmentFixture
	{
		var settings = ChatSettings()
		settings.notifyAboutMentions = notifiesAboutMentions
		settings.soundIsMuted = soundIsMuted

		return ChatEnvironmentFixture(settings: settings)
	}

	@Test("A highlight posts through the port, claims the alert and asks for attention")
	func highlightPostsThroughThePort() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		let posted = try #require(fixture.notifications.posted.first)
		#expect(fixture.notifications.posted.count == 1)
		/* The theme is not installed, so the nickname is formatted with
		 `NicknameFormat.default` rather than by reaching for a theme controller. */
		#expect(posted.title == "alice:")
		#expect(posted.subtitle == channel.name)
		#expect(posted.body == "hi")
		#expect(posted.alerts)
		#expect(posted.playsSound)
		#expect(fixture.notifications.attentionRequests == 1)
		#expect(fixture.notifications.claimedThreads == [posted.payload.threadIdentifier])
	}

	@Test("A quiet notification neither alerts nor asks for attention")
	func quietNotificationDoesNotAskForAttention() throws {
		let fixture = fixture()
		fixture.notifications.claimsAlert = false
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		let posted = try #require(fixture.notifications.posted.first)
		#expect(posted.alerts == false)
		#expect(posted.playsSound == false)
		#expect(fixture.notifications.attentionRequests == 0)
	}

	/// The muted setting travels in the snapshot the session was handed, not
	/// as a second live read of the defaults store.
	@Test("The snapshot's muted switch takes the sound off the notification")
	func mutedSoundComesFromTheSnapshot() throws {
		let fixture = fixture(soundIsMuted: true)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		let posted = try #require(fixture.notifications.posted.first)
		#expect(posted.alerts)
		#expect(posted.playsSound == false)
	}

	/// The conversation the person is reading in the key window needs no banner,
	/// and both facts now come from the window port rather than the app delegate.
	@Test("A selected conversation in the key window posts nothing")
	func selectedConversationInKeyWindowPostsNothing() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		fixture.output.isKeyWindow = true
		fixture.output.select(channel)

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		#expect(fixture.notifications.posted.isEmpty)
	}

	@Test("Mentions switched off refuse a highlight")
	func mentionsSwitchedOffRefuseAHighlight() throws {
		let fixture = fixture(notifiesAboutMentions: false)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		#expect(fixture.notifications.posted.isEmpty)
	}

	/// The banner is withheld for the conversation being read in the key window;
	/// a person using VoiceOver is not reading it with their eyes, so the
	/// announcement is not withheld with it. Whether it is spoken at all is the
	/// presenter's decision.
	@Test("A highlight is announced even when no banner is posted")
	func highlightIsAnnouncedWithoutABanner() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		fixture.output.isKeyWindow = true
		fixture.output.select(channel)

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		#expect(fixture.notifications.posted.isEmpty)
		#expect(fixture.notifications.announcements == [
			String(localized: .ChatNotifications.announcementHighlight("alice", channel.name, "hi")),
		])
	}

	@Test("A conversation with highlights ignored announces nothing")
	func mutedHighlightsAreNotAnnounced() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		var channelConfig = channel.config
		channelConfig.ignoreHighlights = true
		channel.updateConfig(channelConfig)

		session.notifyEvent(.highlight, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		#expect(fixture.notifications.announcements.isEmpty)
	}

	@Test("Only a highlight is announced, not other notifying events")
	func otherEventsAreNotAnnounced() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.notifyEvent(.privateMessage, lineType: .privateMessage, target: channel, nickname: "alice", text: "hi")

		#expect(fixture.notifications.announcements.isEmpty)
	}

	@Test("A connection that drops is announced")
	func droppedConnectionIsAnnounced() {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.setConnectionTransportForTesting(.connected)

		session.changeStateOff()

		#expect(fixture.notifications.announcements == [
			String(localized: .ChatNotifications.announcementDisconnected(session.networkNameAlt)),
		])
	}

	@Test("A disconnect or quit the person asked for is not announced", arguments: [
		SessionConnectionState.Shutdown.disconnecting,
		.quitting,
	])
	func requestedDisconnectIsNotAnnounced(shutdown: SessionConnectionState.Shutdown) {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.setConnectionTransportForTesting(.connected)
		session.setConnectionShutdownForTesting(shutdown)

		session.changeStateOff()

		#expect(fixture.notifications.announcements.isEmpty)
	}

	@Test("/notifysound names its sound through the notification port")
	func notifySoundPlaysThroughThePort() {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)

		session.sendCommand("/notifysound Beep")

		#expect(fixture.notifications.playedSounds == ["Beep"])
	}

	@Test("/notifybubble posts a bubble with the channel it names in its payload")
	func notifyBubblePostsThroughThePort() throws {
		let fixture = fixture()
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		let channel = try #require(session.findConversationOrCreate("#glasstual"))

		session.sendCommand("/notifybubble #glasstual something happened")

		let posted = try #require(fixture.notifications.posted.first)
		#expect(posted.body == "something happened")
		#expect(posted.payload.conversationIdentifier == channel.uniqueIdentifier)
		#expect(posted.playsSound == false)
	}

	// MARK: - The order of decisions

	/// One thing that stands between an event and the person.
	nonisolated enum Circumstance {
		case quitting
		case notificationsOff
		case mutedPerson
		case ownMessage
		case mutedConversation
		/// A timed mute, still running and just over.
		case mutedForAnHour
		case muteJustEnded
		case allMessages
		case mentionsOnly
		case channelMessagesOff
		case highlightsIgnored
		case focusFilter
		case mentionsOff
		/// The conversation is open in the key window.
		case onScreen
		/// Another conversation is open in the key window, and notifications wait
		/// for Glasstual to be in the background.
		case inFront
	}

	/// What the person notices of an event.
	nonisolated enum Outcome {
		case nothing
		/// Spoken to VoiceOver, with no banner.
		case spoken
		case banner
		case spokenAndBanner
	}

	nonisolated struct Decision: CustomTestStringConvertible {
		let event: UserNotificationEvent
		var place = "#glasstual"
		var circumstances: [Circumstance] = []
		let outcome: Outcome

		var testDescription: String {
			"\(event) in \(place), \(circumstances): \(outcome)"
		}
	}

	nonisolated static let decisions: [Decision] = [
		// Nothing in the way.
		Decision(event: .highlight, outcome: .spokenAndBanner),
		Decision(event: .privateMessage, place: "alice", outcome: .banner),
		Decision(event: .newPrivateMessage, place: "alice", outcome: .banner),
		Decision(event: .privateNotice, place: "alice", outcome: .banner),
		Decision(event: .kick, outcome: .banner),
		// A private message or a notice from services, filed in a channel.
		Decision(event: .privateMessage, outcome: .banner),
		Decision(event: .privateNotice, outcome: .banner),

		// What silences everything, a file transfer's question included.
		Decision(event: .highlight, circumstances: [.quitting], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.quitting], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.notificationsOff], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.notificationsOff], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.mutedPerson], outcome: .nothing),
		Decision(event: .kick, circumstances: [.mutedPerson], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.mutedPerson], outcome: .nothing),

		// The reader's own text, but not what the reader does otherwise.
		Decision(event: .highlight, circumstances: [.ownMessage], outcome: .nothing),
		Decision(event: .privateMessage, place: "alice", circumstances: [.ownMessage], outcome: .nothing),
		Decision(event: .kick, circumstances: [.ownMessage], outcome: .banner),

		// A muted conversation and a Focus filter leave a file transfer's question alone.
		Decision(event: .highlight, circumstances: [.mutedConversation], outcome: .nothing),
		Decision(event: .kick, circumstances: [.mutedConversation], outcome: .nothing),
		Decision(event: .privateMessage, place: "alice", circumstances: [.mutedConversation], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.mutedConversation], outcome: .banner),
		Decision(event: .highlight, circumstances: [.focusFilter], outcome: .nothing),
		Decision(event: .privateMessage, place: "alice", circumstances: [.focusFilter], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.focusFilter], outcome: .banner),
		Decision(event: .highlight, circumstances: [.highlightsIgnored], outcome: .nothing),
		Decision(event: .kick, circumstances: [.highlightsIgnored], outcome: .banner),

		// A timed mute counts until its end and no longer.
		Decision(event: .highlight, circumstances: [.mutedForAnHour], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.muteJustEnded], outcome: .spokenAndBanner),
		Decision(event: .privateMessage, place: "alice", circumstances: [.muteJustEnded], outcome: .banner),

		// The level: a channel starts at mentions, a direct conversation at all messages.
		Decision(event: .channelMessage, outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages], outcome: .banner),
		Decision(event: .highlight, circumstances: [.allMessages], outcome: .spokenAndBanner),
		Decision(event: .kick, circumstances: [.mentionsOnly], outcome: .banner),
		Decision(event: .privateMessage, place: "alice", circumstances: [.mentionsOnly], outcome: .nothing),
		Decision(event: .highlight, place: "alice", circumstances: [.mentionsOnly], outcome: .spokenAndBanner),
		Decision(event: .privateNotice, circumstances: [.mentionsOnly], outcome: .banner),
		Decision(event: .channelMessage, circumstances: [.allMessages, .mutedForAnHour], outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages, .mutedPerson], outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages, .ownMessage], outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages, .focusFilter], outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages, .channelMessagesOff], outcome: .nothing),
		Decision(event: .channelMessage, circumstances: [.allMessages, .mentionsOff], outcome: .banner),
		Decision(event: .channelMessage, circumstances: [.allMessages, .onScreen], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.allMessages, .mentionsOff], outcome: .spokenAndBanner),
		Decision(event: .highlight, circumstances: [.allMessages, .mentionsOff, .channelMessagesOff], outcome: .spoken),

		// From here on a highlight has reached the person: it is spoken without a banner.
		Decision(event: .highlight, circumstances: [.mentionsOff], outcome: .spoken),
		Decision(event: .privateMessage, place: "alice", circumstances: [.mentionsOff], outcome: .nothing),
		Decision(event: .kick, circumstances: [.mentionsOff], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.mentionsOff], outcome: .banner),
		Decision(event: .highlight, circumstances: [.onScreen], outcome: .spoken),
		Decision(event: .privateMessage, place: "alice", circumstances: [.onScreen], outcome: .nothing),
		Decision(event: .fileTransferReceiveRequested, place: "alice", circumstances: [.onScreen], outcome: .banner),
		Decision(event: .highlight, circumstances: [.inFront], outcome: .spoken),

		// An earlier refusal keeps a later one from being spoken.
		Decision(event: .highlight, circumstances: [.mutedConversation, .mentionsOff], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.focusFilter, .onScreen], outcome: .nothing),
		Decision(event: .highlight, circumstances: [.mutedPerson, .onScreen], outcome: .nothing),
	]

	@Test("What stands between an event and the person", arguments: Self.decisions)
	func decisionOrder(_ decision: Decision) throws {
		let circumstances = decision.circumstances
		var settings = ChatSettings()
		settings.notifyAboutMentions = circumstances.contains(.mentionsOff) == false
		settings.notifyAboutChannelMessages = circumstances.contains(.channelMessagesOff) == false
		settings.postNotificationsWhileInFocus = circumstances.contains(.inFront) == false
		let fixture = ChatEnvironmentFixture(settings: settings)
		let session = TestServerSession(configDictionary: ["nickname": "me"], nicknamePassword: nil, fixture: fixture)
		let kind: ConversationKind = decision.place.hasPrefix("#") ? .channel : .direct
		let conversation = try #require(session.findConversationOrCreate(decision.place, as: kind))
		var config = conversation.config
		config.pushNotifications = circumstances.contains(.mutedConversation) == false
		if circumstances.contains(.mutedForAnHour) {
			config.mutedUntil = .now.addingTimeInterval(3600)
		} else if circumstances.contains(.muteJustEnded) {
			config.mutedUntil = .now.addingTimeInterval(-1)
		}
		if circumstances.contains(.allMessages) {
			config.notificationLevel = .allMessages
		} else if circumstances.contains(.mentionsOnly) {
			config.notificationLevel = .mentions
		}
		config.ignoreHighlights = circumstances.contains(.highlightsIgnored)
		conversation.updateConfig(config)
		if circumstances.contains(.mutedPerson) {
			session.setUserMuted(true, nickname: "alice")
		}
		if circumstances.contains(.focusFilter) {
			fixture.chatSession.focusFilter = FocusFilterState()
		}
		if circumstances.contains(.onScreen) {
			fixture.output.select(conversation)
		}
		fixture.output.isKeyWindow = circumstances.contains(.onScreen) || circumstances.contains(.inFront)
		fixture.notifications.areNotificationsDisabled = circumstances.contains(.notificationsOff)
		session.isTerminating = circumstances.contains(.quitting)

		session.notifyEvent(
			decision.event, lineType: .privateMessage, target: conversation,
			nickname: circumstances.contains(.ownMessage) ? "me" : "alice", text: "hi"
		)

		let spoken = fixture.notifications.announcements.isEmpty == false
		let posted = fixture.notifications.posted.isEmpty == false
		let outcome: Outcome = switch (spoken, posted) {
		case (false, false): .nothing
		case (true, false): .spoken
		case (false, true): .banner
		case (true, true): .spokenAndBanner
		}
		#expect(outcome == decision.outcome)
	}

	// MARK: - Channel messages

	/// Draws nothing and answers the print completion, where a channel message
	/// becomes a notification.
	private final class CompletingPresentation: ChatItemPresenting {
		let presentationIdentifier = "notification-presentation"

		func print(_: ChatLine, completionBlock: PrintedLineCompletion?) {
			completionBlock?(PrintedLineContext(isHighlight: false, lineNumber: "1"))
		}

		func lastPrintedLine() -> ChatLine? {
			nil
		}

		nonisolated func setTopic(_: String?) {} // nonisolated: pure
		func mark() {}
		func mark(before _: String) {}
		func mark(at _: Date) {}
		func noteReaction(_: String, fromNickname _: String, toMessageIdentifier _: String) {}
		func prependEarlierChatLines(_: [ChatLine]) {}
		func tearDown(_: ChatItemTeardown) {}
	}

	@Test("An ordinary channel message notifies at All Messages and names the channel, and a notice does not")
	func channelMessages() throws {
		var settings = ChatSettings()
		settings.notifyAboutChannelMessages = true
		let fixture = ChatEnvironmentFixture(settings: settings)
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.linePrintObserver = nil
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		let presentation = CompletingPresentation()
		channel.presentation = presentation
		func receive(_ command: String) throws {
			try session.receivePrivmsgAndNotice(#require(
				Message(line: ":alice!u@h \(command) #glasstual :hello", on: session)
			))
		}

		try receive("PRIVMSG")
		#expect(fixture.notifications.posted.isEmpty)

		channel.setNotifications(ConversationNotifications(level: .allMessages, mute: .off))
		try receive("NOTICE")
		#expect(fixture.notifications.posted.isEmpty)
		try receive("PRIVMSG")
		let posted = try #require(fixture.notifications.posted.first)
		#expect(fixture.notifications.posted.count == 1)
		#expect(posted.event == .channelMessage)
		#expect(posted.subtitle == "#glasstual")
		#expect(posted.body == "hello")
	}
}
