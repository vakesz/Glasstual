// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import os
import UserNotifications

/// What the notification center asks the controller, and what the person does
/// with a delivered notification.
extension UserNotificationController: UNUserNotificationCenterDelegate {
	func userNotificationCenter(
		_: UNUserNotificationCenter,
		openSettingsFor _: UNNotification?
	) {
		dependencies.showNotificationSettings()
	}

	func userNotificationCenter(
		_: UNUserNotificationCenter,
		willPresent _: UNNotification
	) async -> UNNotificationPresentationOptions {
		Self.presentationOptions(notificationsAreDisabled: areNotificationsDisabled)
	}

	/** How a notification that arrives while Glasstual is frontmost is shown.

	 `.sound` is part of the answer. Without it the system shows the banner and
	 drops the sound the notification carries, which is every sound for an event
	 raised while the application is in front. */
	static func presentationOptions(notificationsAreDisabled: Bool) -> UNNotificationPresentationOptions {
		notificationsAreDisabled ? [] : [.list, .banner, .sound]
	}

	func userNotificationCenter(
		_: UNUserNotificationCenter,
		didReceive response: UNNotificationResponse
	) async {
		await notificationResponseReceived(
			actionIdentifier: response.actionIdentifier,
			payload: UserNotificationPayload(userInfo: response.notification.request.content.userInfo),
			replyMessage: (response as? UNTextInputNotificationResponse)?.userText
		)
	}

	private func notificationResponseReceived(
		actionIdentifier: String,
		payload: UserNotificationPayload,
		replyMessage: String?
	) async {
		if actionIdentifier == UNNotificationDismissActionIdentifier {
			return
		}

		if let identifier = payload.fileTransferIdentifier {
			fileTransferResponseReceived(
				actionIdentifier: actionIdentifier,
				identifier: identifier,
				payload: payload
			)

			return
		}

		let action = UserNotificationCategory.Action(rawValue: actionIdentifier)

		/* A reply is answered where it was typed. Raising the main window over it,
		 or moving its selection to that conversation, is what the person did not
		 ask for, unless it could not be sent. It is looked at first, so that
		 nothing can return before the text has somewhere to go. */
		if action == .replyToPrivateMessage || action == .replyInChannel {
			await deliverReply(replyMessage, for: payload)
			return
		}

		guard let chatSession = dependencies.chatSession() else {
			return
		}

		/* Marking read and muting are answered where they were chosen too:
		 nothing is raised and the selection stays where it is. */
		if action == .markConversationAsRead {
			markConversationAsRead(for: payload, in: chatSession)
			return
		}
		if action == .muteForOneHour {
			if let conversation = Self.conversation(of: payload, in: chatSession) {
				Self.muteForOneHour(conversation)
			}
			return
		}

		guard let mainWindow = dependencies.mainWindow() else { return }
		ApplicationForeground.bringForward(mainWindow)

		if action == .joinChannel, let invitation = Self.invitation(of: payload, in: chatSession) {
			mainWindow.select(invitation.session)
			invitation.session.joinUnlistedChannelsAndSelectBestMatch([invitation.channel])
			return
		}

		guard let sessionId = payload.sessionIdentifier else {
			return
		}

		guard let conversationId = payload.conversationIdentifier else {
			if let session = chatSession.findSession(withId: sessionId) {
				mainWindow.select(session)
			}

			return
		}

		guard let conversation = chatSession.findConversation(withId: conversationId, onSessionWithId: sessionId) else {
			return
		}

		mainWindow.select(conversation)
	}

	private static func conversation(
		of payload: UserNotificationPayload, in chatSession: ChatSession
	) -> Conversation? {
		guard let sessionId = payload.sessionIdentifier,
		      let conversationId = payload.conversationIdentifier
		else {
			return nil
		}

		return chatSession.findConversation(withId: conversationId, onSessionWithId: sessionId)
	}

	private func markConversationAsRead(for payload: UserNotificationPayload, in chatSession: ChatSession) {
		guard let conversation = Self.conversation(of: payload, in: chatSession) else {
			return
		}

		conversation.associatedSession?.readConversation(conversation)
	}

	/// The mute of the Notifications menu, except that it never ends a longer
	/// one the person has set since the notification arrived.
	static func muteForOneHour(_ conversation: Conversation, from now: Date = .now) {
		var notifications = conversation.config.notifications
		let mute = MuteDuration.oneHour.mute(from: now)

		switch (notifications.activeMute(at: now), mute) {
		case (.untilTurnedOff, _): return
		case let (.until(current), .until(end)) where current >= end: return
		default: break
		}

		notifications.mute = mute
		conversation.setNotifications(notifications)
	}

	/** The channel a Join asks for, and the connection to join it on.

	 The name comes from the server and the notification may be old, so it is
	 checked again: one channel, under this connection's prefixes. */
	static func invitation(
		of payload: UserNotificationPayload, in chatSession: ChatSession
	) -> (session: ServerSession, channel: String)? {
		guard let sessionId = payload.sessionIdentifier,
		      let channel = payload.invitedChannel,
		      let session = chatSession.findSession(withId: sessionId),
		      session.stringIsChannelName(channel),
		      channel.rangeOfCharacter(from: CharacterSet(charactersIn: ",")
		      	.union(.whitespacesAndNewlines).union(.controlCharacters)) == nil
		else {
			return nil
		}

		return (session, channel)
	}

	/// What becomes of the text typed into a notification.
	enum Reply {
		case send(String, to: Conversation, answering: String?)
		/// It can't be sent now: it waits in the message field.
		case draft(String, in: Conversation)
		/// Its conversation is gone: the person is shown the text.
		case undeliverable(String)
	}

	/** Decides what becomes of `text`, or `nil` when there is nothing in it.

	 Text longer than a Shortcuts action may send is not sent either: the
	 message field asks before it floods a conversation. */
	static func reply(
		_ text: String, to payload: UserNotificationPayload, in chatSession: ChatSession?
	) -> Reply? {
		let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard message.isEmpty == false else { return nil }

		guard let chatSession,
		      let conversation = replyDestination(for: payload, in: chatSession),
		      let session = conversation.associatedSession
		else {
			return .undeliverable(message)
		}

		guard canSendReply(to: conversation, on: session), MessageFloodLimit.admits(message) else {
			return .draft(message, in: conversation)
		}

		return .send(
			message,
			to: conversation,
			answering: conversation.isChannel ? payload.messageIdentifier : nil
		)
	}

	private static func canSendReply(to conversation: Conversation, on session: ServerSession) -> Bool {
		guard session.isTerminating == false else { return false }
		/* A direct chat has a connection of its own, open or not whatever the
		 server's is. */
		if conversation.isDirectChat {
			return conversation.directChatConnection?.isConnected == true
		}
		guard session.isLoggedIn, session.isQuitting == false, session.isDisconnecting == false else { return false }
		return conversation.isDirect || (conversation.isChannel && conversation.isActive)
	}

	/** Sends `text` as a message, the way the Send IRC Message action does.

	 The command parser is not involved, so a leading slash is text. */
	static func send(_ text: String, to conversation: Conversation, answering messageIdentifier: String?) {
		conversation.associatedSession?.sendText(
			NSAttributedString(string: text), as: .privmsg, to: conversation, replyIdentifier: messageIdentifier
		)
	}

	/** A reply as the message field has to hold it to send it as written: a
	 line that opens with a slash takes a second one, or it would be a command.

	 `startsLine` is false when the first line joins text already there. */
	static func draftText(for reply: String, startsLine: Bool) -> String {
		reply.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
			.enumerated()
			.map { index, line in
				line.hasPrefix("/") && (index > 0 || startsLine) ? "/" + line : String(line)
			}
			.joined(separator: "\n")
	}

	private func deliverReply(_ replyMessage: String?, for payload: UserNotificationPayload) async {
		guard let replyMessage,
		      let reply = Self.reply(replyMessage, to: payload, in: dependencies.chatSession())
		else {
			return
		}

		switch reply {
		case let .send(text, conversation, messageIdentifier):
			Self.send(text, to: conversation, answering: messageIdentifier)
		case let .draft(text, conversation):
			await keepAsDraft(text, in: conversation)
		case let .undeliverable(text):
			showUndelivered(text)
		}
	}

	private func keepAsDraft(_ text: String, in conversation: Conversation) async {
		guard let mainWindow = dependencies.mainWindow() else {
			showUndelivered(text)
			return
		}

		/* A draft added before the stored ones are back would take the place of
		 the one stored for this conversation. */
		await mainWindow.inputDrafts.restored()

		let identifier = conversation.uniqueIdentifier
		guard dependencies.chatSession()?.findItem(withId: identifier) === conversation else {
			showUndelivered(text)
			return
		}

		let existing = mainWindow.selectedItem === conversation
			? mainWindow.inputTextField.string
			: mainWindow.inputDrafts.waitingDraft(in: identifier)?.text.string ?? ""
		/* Added before the conversation is selected, so that text carried in the
		 field from elsewhere goes back there and is not joined to this. */
		mainWindow.inputDrafts.append(Self.draftText(for: text, startsLine: existing.isEmpty), to: identifier)
		ApplicationForeground.bringForward(mainWindow)
		mainWindow.select(conversation)
	}

	/// Shows a reply that has no conversation to wait in, so that it can be
	/// copied. It is put nowhere it could be sent from.
	private func showUndelivered(_ text: String) {
		if let mainWindow = dependencies.mainWindow() {
			ApplicationForeground.bringForward(mainWindow)
		}

		let request = AlertRequest(
			title: String(localized: .Notifications.replyUndeliveredTitle),
			body: String(localized: .Notifications.replyUndeliveredBody(text)),
			defaultButton: String(localized: .Notifications.replyUndeliveredCopy),
			alternateButton: PromptStrings.Action.close,
			style: .warning
		)

		/* The alert waits for the person, and the system for this response. */
		Task { [presentAlert = dependencies.presentAlert] in
			guard await presentAlert(request) == .default else { return }
			NSPasteboard.general.stringContent = text
		}
	}

	/** The conversation a reply typed into a notification goes to.

	 The one the notification came from, when it is still open. A one-to-one
	 conversation closed since the notification arrived opens again under the
	 nickname the notification carries, so the reply is still sent. `nil` when
	 the connection is gone as well. */
	static func replyDestination(for payload: UserNotificationPayload, in chatSession: ChatSession) -> Conversation? {
		guard let sessionId = payload.sessionIdentifier else {
			return nil
		}

		if let conversationId = payload.conversationIdentifier,
		   let conversation = chatSession.findConversation(withId: conversationId, onSessionWithId: sessionId)
		{
			return conversation
		}

		guard let directNickname = payload.directNickname,
		      let session = chatSession.findSession(withId: sessionId)
		else {
			return nil
		}

		return session.findConversationOrCreate(directNickname, isDirect: true)
	}

	private func fileTransferResponseReceived(
		actionIdentifier: String,
		identifier: String,
		payload: UserNotificationPayload
	) {
		let center = dependencies.fileTransfers()
		let sessionIdentifier = payload.sessionIdentifier

		if actionIdentifier == UserNotificationCategory.Action.declineFileTransfer.rawValue {
			center.declineNotification(for: identifier, sessionIdentifier: sessionIdentifier)
			return
		}

		let accepts = actionIdentifier == UserNotificationCategory.Action.acceptFileTransfer.rawValue

		guard actionIdentifier == UNNotificationDefaultActionIdentifier || accepts else {
			return
		}

		let accept = accepts
			&& payload.fileTransferEventRawValue == Int(UserNotificationEvent.fileTransferReceiveRequested.rawValue)
		/* The transfer may have been cleared before the click arrived. The click
		 still asked for the transfer list, so the list still opens. */
		_ = center.respondToNotification(for: identifier, sessionIdentifier: sessionIdentifier, accept: accept)
		ApplicationForeground.activate()
		center.present()
	}
}
