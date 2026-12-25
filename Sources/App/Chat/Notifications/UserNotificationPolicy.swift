// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What is known about an event when it happens.
struct UserNotificationContext {
	let event: UserNotificationEvent
	/// The application is quitting, or notifications are off altogether.
	var isSilenced = false
	/// The person who caused the event is muted.
	var senderIsMuted = false
	var senderIsLocalUser = false
	/// The conversation the event happened in is muted.
	var conversationIsMuted = false
	/// The channel's mentions do not notify.
	var highlightsAreIgnored = false
	/// The active Focus filter silences the event. Computed from `FocusFilterState`.
	var focusSuppresses = false
	/// What the conversation notifies about, or `nil` for an event outside one.
	var level: NotificationLevel?
	/// The conversation is a channel rather than a person.
	var isInChannel = false

	var notifiesAboutMentions = true
	var notifiesAboutChannelMessages = true
	var postsWhileFocused = true
	var mainWindowIsFocused = false
	var conversationIsSelected = false
}

/// How loudly an event reaches the person.
enum UserNotificationDelivery: Equatable {
	case none
	/// VoiceOver may speak it, but no notification is posted.
	case withoutBanner
	case banner
}

/** Which events reach the person, and how loudly.

 Everything here is a pure function of the context, so the rules are testable
 without a notification centre. */
enum UserNotificationPolicy {
	static func isTextEvent(_ event: UserNotificationEvent) -> Bool {
		switch event {
		case .highlight, .channelMessage, .newPrivateMessage, .privateMessage, .privateNotice:
			true
		default:
			false
		}
	}

	/** What becomes of one event. The first refusal decides, from what the person
	 is not to be told at all down to what they can already see.

	 A muted conversation's unread badge is raised by `setUnreadState`, which is
	 why a refusal here needs no shade of its own. */
	static func delivery(of context: UserNotificationContext) -> UserNotificationDelivery {
		let event = context.event

		/* Muting a person covers everything they do, the question their file
		 transfer asks included. */
		if context.isSilenced || context.senderIsMuted {
			return .none
		}

		if isTextEvent(event), context.senderIsLocalUser {
			return .none
		}

		/* Accepting or declining a file transfer is the notification's own
		 question, and someone is waiting for the answer. A muted conversation, a
		 Focus filter and the switches below leave it alone. */
		if event.isFileTransfer {
			return .banner
		}

		if context.conversationIsMuted || (event == .highlight && context.highlightsAreIgnored) {
			return .none
		}

		if context.focusSuppresses || levelAdmits(context) == false {
			return .none
		}

		guard switchesAdmit(context) else {
			return .withoutBanner
		}

		/* A conversation the person is reading in a window they are looking at
		 needs no banner for what is already on screen. */
		if context.mainWindowIsFocused, context.conversationIsSelected || context.postsWhileFocused == false {
			return .withoutBanner
		}

		return .banner
	}

	/** Whether the conversation's level lets the event through.

	 The level is about what people write in the conversation. A private message
	 or a notice from services that is only filed in a channel was still sent to
	 the person, so a channel's level does not hold it back. */
	private static func levelAdmits(_ context: UserNotificationContext) -> Bool {
		guard context.level == .mentions else { return true }

		return switch context.event {
		case .channelMessage: false
		case .newPrivateMessage, .privateMessage, .privateNotice: context.isInChannel
		default: true
		}
	}

	/// Whether the application-wide switches let the event through. In a channel
	/// set to all messages, a mention is one of them as well as a mention.
	private static func switchesAdmit(_ context: UserNotificationContext) -> Bool {
		switch context.event {
		case .channelMessage:
			context.notifiesAboutChannelMessages
		case .highlight where context.isInChannel && context.level == .allMessages:
			context.notifiesAboutMentions || context.notifiesAboutChannelMessages
		default:
			context.notifiesAboutMentions
		}
	}
}
