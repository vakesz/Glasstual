// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Notification policy")
struct UserNotificationPolicyTests {
	private typealias Context = UserNotificationContext

	private func delivery(
		_ event: UserNotificationEvent, _ change: (inout Context) -> Void = { _ in }
	) -> UserNotificationDelivery {
		var context = Context(event: event)
		change(&context)
		return UserNotificationPolicy.delivery(of: context)
	}

	@Test("A session that is quitting, or that has notifications off, says nothing", arguments: UserNotificationEvent.allCases)
	func silencedSessions(event: UserNotificationEvent) {
		#expect(delivery(event) { $0.isSilenced = true } == .none)
		#expect(delivery(event) == .banner)
	}

	@Test("Our own text is discarded, but our own kick is not")
	func localText() {
		for event in UserNotificationEvent.allCases {
			#expect(delivery(event) { $0.senderIsLocalUser = true }
				== (UserNotificationPolicy.isTextEvent(event) ? .none : .banner), "\(event)")
		}
		#expect(UserNotificationPolicy.isTextEvent(.channelMessage))
	}

	@Test("A muted conversation is refused, and a transfer still asks", arguments: UserNotificationEvent.allCases)
	func mutedConversationsAreRefused(event: UserNotificationEvent) {
		#expect(delivery(event) { $0.conversationIsMuted = true } == (event.isFileTransfer ? .banner : .none))
	}

	@Test("A muted sender raises nothing, a file transfer included", arguments: UserNotificationEvent.allCases)
	func mutedSendersAreRefused(event: UserNotificationEvent) {
		#expect(delivery(event) { $0.senderIsMuted = true } == .none)
	}

	/// A private message filed in a channel was still sent to the person.
	@Test("Mentions Only holds back what people write in the conversation and nothing else", arguments: [false, true])
	func mentionsOnly(isInChannel: Bool) {
		let refused = Set(UserNotificationEvent.allCases.filter { event in
			delivery(event) {
				$0.level = .mentions
				$0.isInChannel = isInChannel
			} == .none
		})
		#expect(refused == (isInChannel
				? [.channelMessage] : [.channelMessage, .newPrivateMessage, .privateMessage, .privateNotice]))
	}

	/// Which application-wide switches are on, and what each event then does in
	/// a channel at `level`.
	@Test("In a channel at All Messages a mention is one of them as well", arguments: [
		(level: NotificationLevel.mentions, mentions: false, all: true, mention: UserNotificationDelivery.withoutBanner),
		(level: .mentions, mentions: true, all: false, mention: .banner),
		(level: .allMessages, mentions: false, all: true, mention: .banner),
		(level: .allMessages, mentions: true, all: false, mention: .banner),
		(level: .allMessages, mentions: false, all: false, mention: .withoutBanner),
	])
	func switches(level: NotificationLevel, mentions: Bool, all: Bool, mention: UserNotificationDelivery) {
		func deliver(_ event: UserNotificationEvent) -> UserNotificationDelivery {
			delivery(event) {
				$0.level = level
				$0.isInChannel = true
				$0.notifiesAboutMentions = mentions
				$0.notifiesAboutChannelMessages = all
			}
		}
		#expect(deliver(.highlight) == mention)
		let ordinary: UserNotificationDelivery = all ? .banner : .withoutBanner
		#expect(deliver(.channelMessage) == (level == .mentions ? .none : ordinary))
	}

	/// The numbers are stored with delivered notifications, so one that was
	/// delivered by an earlier build still names its event.
	@Test("Stored event numbers do not change")
	func storedRawValues() {
		let expected: [UserNotificationEvent: UInt] = [
			.highlight: 1000, .newPrivateMessage: 1001, .channelMessage: 1002,
			.privateMessage: 1004, .privateNotice: 1005, .kick: 1006, .invite: 1007, .addressBookMatch: 1010,
			.fileTransferSendSuccessful: 1011, .fileTransferReceiveSuccessful: 1012,
			.fileTransferSendFailed: 1013, .fileTransferReceiveFailed: 1014, .fileTransferReceiveRequested: 1015,
		]
		#expect(Dictionary(uniqueKeysWithValues: UserNotificationEvent.allCases.map { ($0, $0.rawValue) }) == expected)
	}
}
