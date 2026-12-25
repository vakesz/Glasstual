// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// What ``ReadMarkerSync`` needs of the session besides ``SessionContext``.
protocol ReadMarkerHost: SessionContext {
	var isTerminating: Bool { get }
	var conversationList: [Conversation] { get }

	/// Raises the badge of `conversation` to `count` lines.
	func setUnreadState(for conversation: Conversation, isHighlight: Bool, count: Int)
}

/** `draft/read-marker`: telling the server how far each conversation was read,
 and taking in how far another client read it. */
final class ReadMarkerSync: ConnectionScoped {
	private weak var host: (any ReadMarkerHost)?
	private var state = ReadMarkerTracker()

	init(host: any ReadMarkerHost) {
		self.host = host
	}

	/// The newest point known to have been read in `conversation`: sent by this
	/// session, or reported by the server.
	func sentDate(for conversation: Conversation) -> Date? {
		state.sentDates[conversation.uniqueIdentifier]
	}

	/// The markers waiting to be sent, by conversation identity.
	var pendingDates: [String: Date] {
		state.pendingDates
	}

	/// Whether the debounce that sends the waiting markers is running.
	var isSendScheduled: Bool {
		state.timer?.isActive == true
	}

	// MARK: - Telling the server

	/// Asks how far `conversation` was read.
	func request(for conversation: Conversation) {
		guard let host, isAvailable(for: conversation, on: host) else { return }
		host.send(.markread, arguments: [conversation.name])
	}

	func markConversation(asRead conversation: Conversation) {
		guard let host else { return }
		/* Without a view, the stored conversation is what was read. */
		let viewedDate = if let presentation = conversation.presentation {
			presentation.lastRenderedLineDate()
		} else {
			host.environment.services.scrollback.duplicates
				.newestReadMarkerTimestamp(forView: conversation.uniqueIdentifier)
		}
		guard let date = viewedDate else { return }
		schedule(for: conversation, date: date)
	}

	func schedule(for conversation: Conversation, date: Date) {
		guard let host, isAvailable(for: conversation, on: host), advances(conversation, to: date) else { return }
		let identifier = conversation.uniqueIdentifier
		state.pendingDates[identifier] = max(date, state.pendingDates[identifier] ?? .distantPast)
		if !isSendScheduled {
			state.timer = SessionTimer.once(after: ChatHistoryPolicy.readMarkerDebounceInterval) { [weak self] in
				self?.sendPending()
			}
		}
	}

	/// The debounce window closed.
	func sendPending() {
		let pending = state.pendingDates
		state.pendingDates.removeAll()
		guard let host else { return }
		for (identifier, date) in pending {
			guard let conversation = host.conversationList.first(where: { $0.uniqueIdentifier == identifier }) else { continue }
			send(for: conversation, date: date)
		}
	}

	func send(for conversation: Conversation, date newestDate: Date) {
		guard let host, !host.isTerminating, isAvailable(for: conversation, on: host),
		      advances(conversation, to: newestDate)
		else { return }
		state.sentDates[conversation.uniqueIdentifier] = newestDate
		host.send(.markread, arguments: [
			conversation.name,
			"timestamp=\(ISO8601Timestamp.string(from: newestDate))",
		])
	}

	private func isAvailable(for conversation: Conversation, on host: any ReadMarkerHost) -> Bool {
		ChatHistoryPolicy.canUseServerHistory(
			isLoggedIn: host.isLoggedIn,
			capabilityEnabled: host.environment.settings.synchronizeReadMarkers
				&& host.isCapabilityEnabled(.readMarker),
			isConsole: conversation.isConsole,
			isDirectChat: conversation.isDirectChat,
			isZNCDirectConversation: conversation.isDirect && conversation.isDirectForZNCUser,
			targetFailed: false
		)
	}

	private func advances(_ conversation: Conversation, to date: Date) -> Bool {
		ChatHistoryPolicy.shouldAdvanceMarker(candidate: date, previous: sentDate(for: conversation))
	}

	// MARK: - What the server says

	func receive(_ message: Message) {
		guard let host, message.params.count >= 2, let conversation = host.findConversation(message.params[0]),
		      message.params[1].hasPrefix("timestamp="),
		      let date = ISO8601Timestamp.date(from: String(message.params[1].dropFirst(10)))
		else { return }
		if advances(conversation, to: date) {
			state.sentDates[conversation.uniqueIdentifier] = date
		}
		apply(sentDate(for: conversation) ?? date, to: conversation, on: host)
	}

	/** Brings `conversation`'s badge in line with the point the server says was read.

	 Only what a person said counts on either side of the comparison. A join
	 prints its own line, the topic and the channel modes stamped with now, so a
	 marker from before the join is older than the newest line in the view while
	 nothing in it is unread. */
	private func apply(_ date: Date, to conversation: Conversation, on host: any ReadMarkerHost) {
		let output = host.environment.output
		let newestDate = newestKnownConversationLineDate(for: conversation, on: host)
		if newestDate.map({ $0 > date }) != true {
			if conversation.isUnread || conversation.nicknameHighlightCount > 0 {
				conversation.resetState()
				output?.sidebarNeedsRefresh()
				host.environment.services.updateDockBadge()
			}
			return
		}

		guard let output,
		      !output.isItemVisible(conversation) || !output.isKeyWindow
		else { return }
		conversation.presentation?.mark(at: date)
		/* The lines past the marker may have arrived in a join burst, which is
		 printed without touching the unread count. The server has just said they
		 are unread, so the badge comes from here instead. setUnreadState leaves a
		 conversation selected in the key window alone, and this only ever raises a
		 badge the conversation does not already have: the count is the number of
		 messages past the marker, so it says "these went unread" rather than
		 adding one to whatever a live line had already counted. */
		if conversation.isUnread == false {
			let unreadCount = conversation.presentation?.conversationLineCount(after: date) ?? 0
			host.setUnreadState(for: conversation, isHighlight: false, count: max(1, unreadCount))
		}
	}

	/** The newest line a person wrote in `conversation`, on screen or in storage.

	 A read marker is answered against this rather than the most recent local event:
	 joining prints a join line, a topic and a mode stamped now, and a marker
	 older than that burst does not mean anything in it went unread. */
	private func newestKnownConversationLineDate(
		for conversation: Conversation,
		on host: any ReadMarkerHost
	) -> Date? {
		let viewDate = conversation.presentation?.newestConversationLineDate()
		let storeDate = host.environment.services.scrollback.duplicates
			.newestConversationLineDate(forView: conversation.uniqueIdentifier)
		return [viewDate, storeDate].compactMap(\.self).max()
	}

	// MARK: - Forgetting

	/// Drops what is held for a conversation that is going away.
	func forget(_ conversation: Conversation) {
		state.sentDates.removeValue(forKey: conversation.uniqueIdentifier)
		state.pendingDates.removeValue(forKey: conversation.uniqueIdentifier)
	}

	/// Drops the markers waiting to be sent, and the wait.
	func discardPending() {
		cancelScheduledWork()
		state.pendingDates.removeAll()
	}

	func connectionDidReset() {
		state.sentDates.removeAll()
		discardPending()
	}

	func cancelScheduledWork() {
		state.timer?.stop()
	}
}
