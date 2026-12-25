// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation
@testable import Glasstual
import Testing
import UserNotifications

@MainActor
@Suite("Notification controller", .serialized)
struct UserNotificationControllerTests {
	@Test("A thread identifier needs a session, and takes the channel when there is one")
	func threadIdentifierCombinesSessionAndChannel() {
		#expect(UserNotificationPayload(conversationIdentifier: "chan").threadIdentifier == nil)
		#expect(UserNotificationPayload(sessionIdentifier: "session-a").threadIdentifier == "session-a")
		#expect(
			UserNotificationPayload(sessionIdentifier: "session-a", conversationIdentifier: "chan-b").threadIdentifier
				== "session-a-chan-b"
		)
	}

	@Test("A notification without a channel is in scope only when no channel is asked for")
	func userInfoScopeMatchingTreatsNilChannelsAsEqual() {
		let sessionOnly: [AnyHashable: Any] = [UserNotificationPayload.sessionIdentifierKey: "c1"]
		let withChannel: [AnyHashable: Any] = [
			UserNotificationPayload.sessionIdentifierKey: "c1",
			UserNotificationPayload.conversationIdentifierKey: "ch1",
		]

		#expect(UserNotificationController.isNotification(
			userInfo: sessionOnly,
			inScopeOfSessionIdentifier: "c1",
			conversationIdentifier: nil
		))

		#expect(UserNotificationController.isNotification(
			userInfo: sessionOnly,
			inScopeOfSessionIdentifier: "c1",
			conversationIdentifier: "ch1"
		) == false)

		#expect(UserNotificationController.isNotification(
			userInfo: withChannel,
			inScopeOfSessionIdentifier: "c1",
			conversationIdentifier: "ch1"
		))

		#expect(UserNotificationController.isNotification(
			userInfo: withChannel,
			inScopeOfSessionIdentifier: "c2",
			conversationIdentifier: "ch1"
		) == false)
	}

	@Test("Reading a conversation cancels only its in-flight notifications", arguments: [nil, "channel"] as [String?])
	func readingConversationCancelsPendingDeliveries(conversation: String?) async {
		var deliveries = UserNotificationDeliveries()
		let matching = Task<Void, Never> {}
		let otherConversation = Task<Void, Never> {}
		let otherSession = Task<Void, Never> {}
		deliveries.insert(matching, identifier: "matching", payload: UserNotificationPayload(
			sessionIdentifier: "session", conversationIdentifier: conversation
		))
		deliveries.insert(otherConversation, identifier: "other-conversation", payload: UserNotificationPayload(
			sessionIdentifier: "session", conversationIdentifier: "other"
		))
		deliveries.insert(otherSession, identifier: "other-session", payload: UserNotificationPayload(
			sessionIdentifier: "other", conversationIdentifier: conversation
		))

		deliveries.cancel(for: "session", conversationIdentifier: conversation)

		#expect(matching.isCancelled)
		#expect(otherConversation.isCancelled == false)
		#expect(otherSession.isCancelled == false)
		await matching.value
		await otherConversation.value
		await otherSession.value
	}

	@Test("Muting cancels outstanding deliveries after completed requests leave the queue")
	func mutingCancelsOutstandingDeliveries() async {
		var deliveries = UserNotificationDeliveries()
		let completed = Task<Void, Never> {}
		let pending = Task<Void, Never> {}
		deliveries.insert(completed, identifier: "completed", payload: UserNotificationPayload(sessionIdentifier: "session"))
		deliveries.insert(pending, identifier: "pending", payload: UserNotificationPayload(sessionIdentifier: "session"))
		deliveries.complete("completed")

		deliveries.cancelAll()

		#expect(completed.isCancelled == false)
		#expect(pending.isCancelled)
		await completed.value
		await pending.value
	}

	/** What the delegate answers for a notification that arrives while Glasstual
	 is frontmost. The options are the whole of what the system then does with
	 it: without `.sound` the banner appears and the sound the notification
	 carries is dropped, which was every sound raised while the application was
	 in front. */
	@Test("A notification presented in the foreground keeps its sound")
	func foregroundPresentationKeepsTheSound() {
		let presented = UserNotificationController.presentationOptions(notificationsAreDisabled: false)

		#expect(presented.contains(.sound))
		#expect(presented.contains(.banner))
		#expect(presented.contains(.list))
		#expect(UserNotificationController.presentationOptions(notificationsAreDisabled: true).isEmpty)
	}

	/// A muted conversation stops before anything is built for the event.
	@Test("A muted conversation is refused, and a file transfer still asks")
	func muteSilencesAConversationButNotATransfer() {
		func admits(_ event: UserNotificationEvent, muted: Bool) -> Bool {
			UserNotificationPolicy.delivery(of: UserNotificationContext(event: event, conversationIsMuted: muted)) != .none
		}

		#expect(admits(.highlight, muted: true) == false)
		#expect(admits(.highlight, muted: false))
		#expect(admits(.fileTransferReceiveRequested, muted: true))
	}

	@Test("Mentions and private messages post while the person asks for them")
	func mentionsPostWhenWanted() {
		func posts(_ event: UserNotificationEvent, mentions: Bool = true) -> Bool {
			UserNotificationPolicy.delivery(of: UserNotificationContext(event: event, notifiesAboutMentions: mentions)) == .banner
		}

		#expect(posts(.highlight))
		#expect(posts(.privateMessage))
		#expect(posts(.kick))
		#expect(posts(.highlight, mentions: false) == false)
		// A transfer asks a question the transcript cannot answer.
		#expect(posts(.fileTransferReceiveRequested, mentions: false))
	}

	/// A conversation the person is reading needs no banner for what is already
	/// on screen.
	@Test("Nothing posts for the conversation in front of the person")
	func focusedSelectionSuppressesTheNotification() {
		#expect(UserNotificationPolicy.delivery(of: UserNotificationContext(
			event: .highlight, postsWhileFocused: true, mainWindowIsFocused: true, conversationIsSelected: true
		)) == .withoutBanner)

		#expect(UserNotificationPolicy.delivery(of: UserNotificationContext(
			event: .highlight, postsWhileFocused: false, mainWindowIsFocused: true, conversationIsSelected: false
		)) == .withoutBanner)
	}

	/** A reply typed into a notification went nowhere once the query it came
	 from had been closed, because the channel identifier no longer found
	 anything. The notification carries the nickname, so the query opens again. */
	@Test("A reply to a closed query opens the query again")
	func replyToAClosedQueryReopensIt() throws {
		let fixture = ChatEnvironmentFixture()
		let session = fixture.chatSession.createSession(with: ServerConfig(connectionName: "Replies"))
		let query = try #require(session.findConversationOrCreate("alice", isDirect: true))
		let payload = UserNotificationPayload(
			sessionIdentifier: session.uniqueIdentifier,
			conversationIdentifier: query.uniqueIdentifier,
			directNickname: "alice"
		)

		#expect(UserNotificationController.replyDestination(for: payload, in: fixture.chatSession) === query)

		fixture.chatSession.destroyConversation(query)

		let reopened = try #require(UserNotificationController.replyDestination(for: payload, in: fixture.chatSession))
		#expect(reopened.isDirect)
		#expect(reopened.name == "alice")
		#expect(reopened !== query)
	}

	@Test("A reply with no query name or no connection has nowhere to go")
	func replyWithoutADestinationIsDropped() {
		let fixture = ChatEnvironmentFixture()
		let session = fixture.chatSession.createSession(with: ServerConfig(connectionName: "Replies"))

		#expect(UserNotificationController.replyDestination(
			for: UserNotificationPayload(sessionIdentifier: session.uniqueIdentifier, conversationIdentifier: "gone"),
			in: fixture.chatSession
		) == nil)
		#expect(UserNotificationController.replyDestination(
			for: UserNotificationPayload(sessionIdentifier: "no-such-session", directNickname: "alice"),
			in: fixture.chatSession
		) == nil)
	}

	/// Each category has to say something in place of a hidden preview, and
	/// the summary format has to keep the count the system fills in.
	@Test("Every category has a hidden-preview placeholder and a counted summary", arguments: UserNotificationCategory.allCases)
	func categoriesDescribeHiddenPreviewsAndStacks(category: UserNotificationCategory) {
		let registered = category.userNotificationCategory

		#expect(registered.identifier == category.rawValue)
		#expect(registered.hiddenPreviewsBodyPlaceholder.isEmpty == false)
		#expect(registered.categorySummaryFormat.contains("%u"))
	}

	private func actions(
		_ event: UserNotificationEvent,
		to audience: NotificationReplyAudience = .nobody,
		offersJoin: Bool = false
	) -> [UserNotificationCategory.Action] {
		UserNotificationCategory(event: event, replyAudience: audience, offersJoin: offersJoin)
			.userNotificationCategory.actions.compactMap { UserNotificationCategory.Action(rawValue: $0.identifier) }
	}

	@Test("A channel message or mention offers a reply in the channel, a muting and Mark as Read")
	func channelMessagesCarryTheirActions() {
		for event: UserNotificationEvent in [.highlight, .channelMessage] {
			#expect(actions(event, to: .channel) == [.replyInChannel, .muteForOneHour, .markConversationAsRead])
		}
	}

	@Test("A direct conversation keeps its own reply, for a mention in it too")
	func directMessagesCarryTheirActions() {
		for event: UserNotificationEvent in [.privateMessage, .newPrivateMessage, .highlight] {
			#expect(actions(event, to: .person) == [.replyToPrivateMessage, .muteForOneHour, .markConversationAsRead])
		}
	}

	@Test("A notice, and a message not everybody there saw, offers no reply")
	func unanswerableMessagesOfferNoReply() {
		#expect(actions(.privateNotice, to: .channel) == [.muteForOneHour, .markConversationAsRead])
		#expect(actions(.privateMessage, to: .nobody) == [.muteForOneHour, .markConversationAsRead])
		#expect(actions(.highlight, to: .nobody) == [.muteForOneHour, .markConversationAsRead])
	}

	@Test("Only an invitation there is something to join from offers Join")
	func invitationsCarryJoin() {
		#expect(actions(.invite, offersJoin: true) == [.joinChannel])
		for event: UserNotificationEvent in [.kick, .invite, .addressBookMatch] {
			#expect(actions(event).isEmpty)
		}
	}

	@Test("A file transfer request offers Accept and Decline, neither of them destructive")
	func fileTransfersCarryTheirActions() {
		#expect(actions(.fileTransferReceiveRequested) == [.acceptFileTransfer, .declineFileTransfer])
		let category = UserNotificationCategory.fileTransfer.userNotificationCategory
		#expect(category.actions.allSatisfy { $0.options.contains(.destructive) == false })
	}
}

@Suite("VoiceOver announcements")
struct VoiceOverAnnouncementTests {
	@Test("An announcement carries its text at high priority")
	func announcementIsHighPriority() {
		let userInfo = VoiceOverAnnouncement.userInfo(for: "Disconnected from Libera")

		#expect(userInfo[.announcement] as? String == "Disconnected from Libera")
		#expect(userInfo[.priority] as? Int == NSAccessibilityPriorityLevel.high.rawValue)
	}
}
