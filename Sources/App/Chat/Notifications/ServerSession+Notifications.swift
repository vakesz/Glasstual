// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	/** Raises one event: the Dock bounce and the notification itself.

	 `UserNotificationPolicy` decides whether the event reaches the person at
	 all. Whatever does not is already in the transcript with an unread badge
	 against it.

	 `messageIdentifier` is the `msgid` a reply answers, `invitedChannel` the
	 channel the notification offers to join, and `reachedOnlySome` says the
	 message was not for everybody in `target`. */
	func notifyEvent(
		_ event: UserNotificationEvent,
		lineType: ChatLineKind,
		target: Conversation? = nil,
		nickname: String? = nil,
		text: String? = nil,
		messageIdentifier: String? = nil,
		invitedChannel: String? = nil,
		reachedOnlySome: Bool = false,
		userInfo suppliedUserInfo: UserNotificationPayload? = nil
	) {
		guard let presenter = environment.services.notifications else { return }

		let delivery = UserNotificationPolicy.delivery(of: notificationContext(
			for: event, target: target, nickname: nickname, isSilenced: isTerminating || presenter.areNotificationsDisabled
		))
		guard delivery != .none else { return }

		/* Spoken whether or not a banner follows: the conversation being open
		 in the key window is what the banner is withheld for, and a person who
		 cannot see the transcript still needs to hear the highlight. The
		 presenter decides whether the person asked for it. */
		if event == .highlight, let nickname, let text {
			presenter.announce(String(localized: .ChatNotifications.announcementHighlight(
				nickname,
				target?.name ?? networkNameAlt,
				(text as NSString).stripIRCEffects
			)))
		}

		guard delivery == .banner, let content = userNotificationContent(
			for: event,
			lineType: lineType,
			target: target,
			nickname: nickname,
			text: text
		) else { return }

		let payload = suppliedUserInfo ?? UserNotificationPayload(
			sessionIdentifier: uniqueIdentifier,
			conversationIdentifier: target?.uniqueIdentifier,
			directNickname: target?.isDirect == true ? target?.name : nil,
			messageIdentifier: target?.isChannel == true ? messageIdentifier : nil,
			invitedChannel: invitedChannel
		)

		/* Only the first alert of a burst in one conversation interrupts; the
		 ones behind it are added to Notification Center quietly. */
		let alerts = presenter.claimsAlert(inThread: payload.threadIdentifier)

		if alerts {
			presenter.requestUserAttention()
		}

		presenter.post(PendingUserNotification(
			event: event,
			title: content.title,
			subtitle: content.subtitle,
			body: content.body,
			payload: payload,
			replyAudience: reachedOnlySome ? .nobody : Self.replyAudience(of: target),
			alerts: alerts,
			playsSound: alerts && environment.settings.soundIsMuted == false
		))
	}

	private static func replyAudience(of target: Conversation?) -> NotificationReplyAudience {
		guard let target else { return .nobody }
		if target.isChannel {
			return .channel
		}
		return target.isDirect || target.isDirectChat ? .person : .nobody
	}

	/// Everything the policy weighs for one event, read as it is now.
	private func notificationContext(
		for event: UserNotificationEvent, target: Conversation?, nickname: String?, isSilenced: Bool
	) -> UserNotificationContext {
		UserNotificationContext(
			event: event,
			isSilenced: isSilenced,
			senderIsMuted: nickname.map(isUserMuted(nickname:)) ?? false,
			senderIsLocalUser: nickname.map(nicknameIsMyself) ?? false,
			conversationIsMuted: target?.config.notifications.isMuted(at: .now) ?? false,
			highlightsAreIgnored: target?.config.ignoreHighlights ?? false,
			focusSuppresses: environment.services.chatSession?.focusFilter?.suppresses(
				event: event,
				network: config.uniqueIdentifier,
				isDirect: target.map(\.isDirect)
			) ?? false,
			level: target?.config.effectiveNotificationLevel,
			isInChannel: target?.isChannel ?? false,
			notifiesAboutMentions: environment.settings.notifyAboutMentions,
			notifiesAboutChannelMessages: environment.settings.notifyAboutChannelMessages,
			postsWhileFocused: environment.settings.postNotificationsWhileInFocus,
			mainWindowIsFocused: output.map { window in window.isKeyWindow || window.isMainWindow } == true,
			conversationIsSelected: output?.isItemSelected(target) == true
		)
	}

	/** What one event's notification says.

	 The title is who or what it is about, the subtitle is where it happened and
	 the body is the detail, the shape Messages and Mail use. */
	private func userNotificationContent(
		for event: UserNotificationEvent,
		lineType: ChatLineKind,
		target: Conversation?,
		nickname: String?,
		text: String?
	) -> UserNotificationContent? {
		switch event {
		case .highlight, .channelMessage, .newPrivateMessage, .privateMessage, .privateNotice:
			textUserNotificationContent(
				for: event,
				lineType: lineType,
				target: target,
				nickname: nickname,
				text: text
			)

		case .fileTransferSendSuccessful, .fileTransferReceiveSuccessful, .fileTransferSendFailed,
		     .fileTransferReceiveFailed, .fileTransferReceiveRequested:
			nickname.map {
				UserNotificationContent(title: String(localized: event.title), subtitle: $0, body: text)
			}

		case .addressBookMatch:
			text.map {
				UserNotificationContent(
					title: String(localized: event.title),
					subtitle: networkNameAlt,
					body: $0
				)
			}

		case .kick:
			kickUserNotificationContent(target: target, nickname: nickname, reason: text)

		case .invite:
			inviteUserNotificationContent(nickname: nickname, channelName: text)
		}
	}

	/** Who said it, where, and what they said -- as three fields.

	 A message notification reads like every other one on the system: the
	 nickname in the title, the conversation in the subtitle, the message in the
	 body. An action keeps its composed "nickname does something" body, because
	 there the nickname is part of the sentence. */
	private func textUserNotificationContent(
		for event: UserNotificationEvent,
		lineType: ChatLineKind,
		target: Conversation?,
		nickname: String?,
		text: String?
	) -> UserNotificationContent? {
		guard let nickname, let text else { return nil }

		let location = event == .highlight || event == .channelMessage ? target?.name : nil
		let isAction = lineType == .action || lineType == .actionNoHighlight
		let body = isAction
			? String(localized: .ChatNotifications.bodyActionWithNickname(nickname, text))
			: text

		return UserNotificationContent(
			title: notificationSenderTitle(nickname, in: target),
			subtitle: location,
			body: body
		)
	}

	/** The sender as a notification title: "Display Name (nickname)" when they
	 set a display name that may be shown beside their nickname, and the
	 nickname alone otherwise. */
	func notificationSenderTitle(_ nickname: String, in target: Conversation?) -> String {
		let formatted = formatNickname(nickname, in: target)

		guard environment.settings.showsServerProfiles, let user = findUser(nickname) else { return formatted }

		/* Everyone the session knows, not only the target's members: a query or
		 a notification without a conversation has no members to compare with,
		 and the title has to name the sender unmistakably either way. */
		var others = userIndex.values.map(\.nickname)
		others.removeAll { casefoldNickname($0) == casefoldNickname(nickname) }
		let collisions = ProfileNamePresentation.collisionForms(
			nicknames: others, localNickname: userNickname, casefold: casefoldNickname
		)

		guard let displayName = ProfileNamePresentation.displayName(
			for: user.profile, nickname: nickname, collisions: collisions, casefold: casefoldNickname
		) else { return formatted }

		return String(localized: .ChatNotifications.titleDisplayNameNickname(displayName, formatted))
	}

	private func kickUserNotificationContent(
		target: Conversation?,
		nickname: String?,
		reason: String?
	) -> UserNotificationContent? {
		guard let nickname, let target else { return nil }

		let body = if let reason, reason.isEmpty == false {
			String(localized: .ChatNotifications.bodyKicked(nickname, reason))
		} else {
			String(localized: .ChatNotifications.bodyKickedWithoutReason(nickname))
		}

		return UserNotificationContent(title: String(localized: .ChatNotifications.typeKicked), subtitle: target.name, body: body)
	}

	private func inviteUserNotificationContent(nickname: String?, channelName: String?) -> UserNotificationContent? {
		guard let nickname, let channelName else { return nil }

		return UserNotificationContent(
			title: String(localized: .ChatNotifications.typeChannelInvitation),
			subtitle: networkNameAlt,
			body: String(localized: .ChatNotifications.bodyInvited(nickname, channelName))
		)
	}
}
