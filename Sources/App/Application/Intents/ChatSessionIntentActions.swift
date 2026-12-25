// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** Answers Shortcuts, Siri and Spotlight from the live chat session.

 Sends go through `ServerSession.sendText`, which delivers the text as a
 message. The command parser is not involved, so a message that starts with a
 slash reaches the channel as written. */
@MainActor
final class ChatSessionIntentActions: IntentActions {
	private static let readinessTimeout = Duration.seconds(20)
	private static let readinessPoll = Duration.milliseconds(500)

	private let chatSession: @MainActor () -> ChatSession?
	private let openLink: @MainActor (String) -> Void
	private let now: @MainActor () -> Date

	init(
		chatSession: @escaping @MainActor () -> ChatSession?,
		openLink: @escaping @MainActor (String) -> Void,
		now: @escaping @MainActor () -> Date = { .now }
	) {
		self.chatSession = chatSession
		self.openLink = openLink
		self.now = now
	}

	func servers() -> [IntentServerSnapshot] {
		(chatSession()?.sessions ?? []).map {
			IntentServerSnapshot(id: $0.uniqueIdentifier, name: $0.networkNameAlt, isConnected: $0.isLoggedIn)
		}
	}

	func conversations() -> [IntentConversationSnapshot] {
		var snapshots: [IntentConversationSnapshot] = []
		for session in chatSession()?.sessions ?? [] {
			for conversation in session.conversationList {
				let kind: IntentConversationSnapshot.Kind
				if conversation.isChannel {
					kind = .channel
				} else if conversation.isDirect {
					kind = .directMessage
				} else {
					continue
				}
				snapshots.append(IntentConversationSnapshot(
					id: conversation.uniqueIdentifier,
					serverID: session.uniqueIdentifier,
					serverName: session.networkNameAlt,
					name: conversation.name,
					kind: kind
				))
			}
		}
		return snapshots
	}

	func sendMessage(_ text: String, toConversation id: String) async throws(IntentActionError) {
		let message = try IntentMessage.validated(text)
		guard let chatSession = chatSession() else { throw .applicationNotReady }
		guard let conversation = chatSession.findItem(withId: id) as? Conversation,
		      let session = conversation.associatedSession
		else { throw .conversationNotFound }

		try await awaitReady(session)
		session.sendText(NSAttributedString(string: message), as: .privmsg, to: conversation)
	}

	func joinChannel(_ name: String, onServer id: String) async throws(IntentActionError) {
		let channel = try IntentMessage.channelName(name)
		let session = try server(id)
		try await awaitReady(session)
		session.joinUnlistedChannel(channel)
	}

	func connect(server id: String) throws(IntentActionError) {
		let session = try server(id)
		guard session.isConnecting == false, session.isConnected == false else { return }
		session.connect()
	}

	func disconnect(server id: String) throws(IntentActionError) {
		try server(id).quit()
	}

	func openConversation(id: String) throws(IntentActionError) {
		guard let chatSession = chatSession() else { throw .applicationNotReady }
		guard chatSession.findItem(withId: id) != nil,
		      let link = ApplicationLink.conversationLink(identifier: id)
		else { throw .conversationNotFound }
		openLink(link)
	}

	/** Goes through `toggleAwayStatus`, so the away is the user's own: an idle
	 or Focus away ending does not clear it. */
	func setAway(_ message: String?, onServer id: String?) async throws(IntentActionError) {
		let comment = try IntentAway.validated(message)
		for session in try await awayTargets(onServer: id) {
			session.toggleAwayStatus(true, withComment: comment)
		}
	}

	func setPresent(onServer id: String?) async throws(IntentActionError) {
		for session in try await awayTargets(onServer: id) {
			session.toggleAwayStatus(false, withComment: nil)
		}
	}

	func markAsRead(conversation id: String?) throws(IntentActionError) {
		for conversation in try conversations(identifiedBy: id) {
			conversation.associatedSession?.readConversation(conversation)
		}
	}

	func unreadCount(_ kind: IntentUnreadKind, in id: String?) throws(IntentActionError) -> Int {
		try conversations(identifiedBy: id).reduce(0) { total, conversation in
			switch kind {
			case .messages: total + conversation.unreadCount
			case .mentions: total + conversation.nicknameHighlightCount
			}
		}
	}

	/// Saves through the call the Notifications menu makes. All Messages and
	/// Mentions Only end a mute; Muted leaves the level as it was.
	func setNotifications(
		_ level: IntentNotificationLevel,
		minutes: Int?,
		conversation id: String
	) throws(IntentActionError) -> NotificationMute {
		let mute = try IntentMute.of(level, minutes: minutes, from: now())
		for conversation in try conversations(identifiedBy: id) {
			var notifications = conversation.config.notifications
			if let chosen = level.level {
				notifications.level = chosen
			}
			notifications.mute = mute
			conversation.setNotifications(notifications)
		}
		return mute
	}

	/// A filter delivered before there is a chat session is read again once the
	/// launch has made one: see ``GlasstualFocusFilter/restoreActiveFilter(in:)``.
	func setFocusFilter(_ state: FocusFilterState?) {
		chatSession()?.setFocusFilter(state)
	}

	private func server(_ id: String) throws(IntentActionError) -> ServerSession {
		guard let chatSession = chatSession() else { throw .applicationNotReady }
		guard let session = chatSession.findSession(withId: id) else { throw .serverNotFound }
		return session
	}

	/// The named server, waited for, or else every server that is logged in.
	private func awayTargets(onServer id: String?) async throws(IntentActionError) -> [ServerSession] {
		if let id {
			let session = try server(id)
			try await awaitReady(session)
			return [session]
		}
		guard let chatSession = chatSession() else { throw .applicationNotReady }
		let loggedIn = chatSession.sessions.filter(\.isLoggedIn)
		guard loggedIn.isEmpty == false else { throw .notConnected }
		return loggedIn
	}

	/// The conversation with `id`, or with `nil` every one there is.
	private func conversations(identifiedBy id: String?) throws(IntentActionError) -> [Conversation] {
		guard let chatSession = chatSession() else { throw .applicationNotReady }
		guard let id else { return chatSession.sessions.flatMap(\.conversationList) }
		guard let conversation = chatSession.findItem(withId: id) as? Conversation else {
			throw .conversationNotFound
		}
		return [conversation]
	}

	/// Waits, bounded, for a server that is connecting, or waiting out the delay
	/// before it connects, to finish logging in, so a shortcut run right after
	/// launch does not fail on a race.
	private func awaitReady(_ session: ServerSession) async throws(IntentActionError) {
		let deadline = ContinuousClock.now + Self.readinessTimeout
		while true {
			switch IntentServerReadiness.of(
				isLoggedIn: session.isLoggedIn,
				isConnecting: session.isConnecting || session.isReconnecting
					|| session.scheduled.connection != nil,
				isConnected: session.isConnected
			) {
			case .ready:
				return
			case .unavailable:
				throw .notConnected
			case .wait:
				guard ContinuousClock.now < deadline, Task.isCancelled == false else { throw .notConnected }
				try? await Task.sleep(for: Self.readinessPoll)
			}
		}
	}
}
