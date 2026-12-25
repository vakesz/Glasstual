// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import UserNotifications

/** The notification categories Glasstual registers, one per kind of
 notification it posts.

 A category names the actions the system offers on a notification. It also
 names the text the system shows in place of the notification when the person
 hides previews, and the summary under a stack of notifications from one
 thread. The raw values are stored with every delivered notification: a
 notification already in Notification Centre when one of them changes keeps
 naming a category the application no longer registers, and so loses its
 actions. */
enum UserNotificationCategory: String, CaseIterable {
	/// Messages that offer no reply, such as a notice.
	case activity = "GlasstualNotificationCategoryActivity"
	/// Mentions and messages in a channel.
	case channelMessage = "GlasstualNotificationCategoryChannelMessage"
	/// Kicks, address book matches, connection changes and invitations there is
	/// nothing to join from: events that are not a message, so there is no
	/// conversation to mark read.
	case event = "GlasstualNotificationCategoryEvent"
	case fileTransfer = "GlasstualNotificationCategoryFileTransfer"
	case invitation = "GlasstualNotificationCategoryInvitation"
	case privateMessage = "GlasstualNotificationCategoryPrivateMessage"

	/// The actions a notification offers, by the identifier the system reports
	/// back when the person picks one.
	enum Action: String {
		case acceptFileTransfer = "GlasstualNotificationActionAcceptFileTransfer"
		case declineFileTransfer = "GlasstualNotificationActionDeclineFileTransfer"
		case replyToPrivateMessage = "GlasstualNotificationActionReplyToPrivateMessage"
		case markConversationAsRead = "GlasstualNotificationActionMarkConversationAsRead"
		case replyInChannel = "GlasstualNotificationActionReplyInChannel"
		case muteForOneHour = "GlasstualNotificationActionMuteForOneHour"
		case joinChannel = "GlasstualNotificationActionJoinChannel"
	}

	init(event: UserNotificationEvent, replyAudience: NotificationReplyAudience, offersJoin: Bool) {
		switch event {
		case .fileTransferReceiveRequested: self = .fileTransfer
		case .highlight, .channelMessage, .newPrivateMessage, .privateMessage:
			self = switch replyAudience {
			case .channel: .channelMessage
			case .person: .privateMessage
			case .nobody: .activity
			}
		case .privateNotice: self = .activity
		case .invite: self = offersJoin ? .invitation : .event
		default: self = .event
		}
	}

	var userNotificationCategory: UNNotificationCategory {
		UNNotificationCategory(
			identifier: rawValue,
			actions: actions,
			intentIdentifiers: [],
			hiddenPreviewsBodyPlaceholder: hiddenPreviewsBodyPlaceholder,
			categorySummaryFormat: summaryFormat,
			options: [.customDismissAction]
		)
	}

	private var actions: [UNNotificationAction] {
		switch self {
		case .activity:
			[muteAction, markAsReadAction]
		case .channelMessage:
			[
				replyAction(.replyInChannel, title: String(localized: .Notifications.replyInChannelAction)),
				muteAction,
				markAsReadAction,
			]
		case .invitation:
			[
				UNNotificationAction(
					identifier: Action.joinChannel.rawValue,
					title: String(localized: .Notifications.joinChannelAction),
					options: [.foreground]
				),
			]
		case .event:
			[]
		case .fileTransfer:
			[
				UNNotificationAction(
					identifier: Action.acceptFileTransfer.rawValue,
					title: PromptStrings.Action.accept,
					options: [.foreground]
				),
				/* Declining from the notification is the other answer the request
					asks for. Without it, the only way to say no was to open the
					transfer list and stop the transfer there. */
				UNNotificationAction(
					identifier: Action.declineFileTransfer.rawValue,
					title: String(localized: .Notifications.fileTransferDeclineAction),
					options: []
				),
			]
		case .privateMessage:
			[
				replyAction(.replyToPrivateMessage, title: String(localized: .Notifications.replyActionTitle)),
				muteAction,
				markAsReadAction,
			]
		}
	}

	/// An action that takes the text of the reply in the notification.
	private func replyAction(_ action: Action, title: String) -> UNTextInputNotificationAction {
		UNTextInputNotificationAction(
			identifier: action.rawValue,
			title: title,
			options: [],
			textInputButtonTitle: String(localized: .Notifications.replySendButton),
			textInputPlaceholder: String(localized: .Notifications.replyPlaceholder)
		)
	}

	private var muteAction: UNNotificationAction {
		UNNotificationAction(
			identifier: Action.muteForOneHour.rawValue,
			title: String(localized: .Notifications.muteOneHourAction),
			options: []
		)
	}

	/// Clears the conversation's unread state without bringing Glasstual forward:
	/// the person has read it elsewhere, or does not mean to.
	private var markAsReadAction: UNNotificationAction {
		UNNotificationAction(
			identifier: Action.markConversationAsRead.rawValue,
			title: String(localized: .Notifications.markAsReadAction),
			options: []
		)
	}

	/// What the system shows instead of the title and body when the person
	/// hides notification previews.
	private var hiddenPreviewsBodyPlaceholder: String {
		switch self {
		case .activity, .channelMessage, .event, .invitation: String(localized: .Notifications.hiddenPreviewActivity)
		case .fileTransfer: String(localized: .Notifications.hiddenPreviewFileTransfer)
		case .privateMessage: String(localized: .Notifications.hiddenPreviewPrivateMessage)
		}
	}

	/// The summary under a collapsed stack. The system replaces `%u` with how
	/// many notifications the stack holds.
	private var summaryFormat: String {
		/* The system counts the stack and puts the number where `%u` is, so the
		 format has to reach it with `%u` still in it. The catalog entries take
		 the placeholder as their argument for that reason. */
		let count = "%u"

		return switch self {
		case .activity, .channelMessage, .event, .invitation: String(localized: .Notifications.summaryActivity(count))
		case .fileTransfer: String(localized: .Notifications.summaryFileTransfers(count))
		case .privateMessage: String(localized: .Notifications.summaryPrivateMessages(count))
		}
	}
}
