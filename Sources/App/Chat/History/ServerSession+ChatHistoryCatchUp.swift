// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Catching a conversation up, and filling the gap a catch-up left.
extension ServerSession {
	/// Asks for what `conversation` missed, and offers the gap an earlier
	/// catch-up left in it.
	func requestChatHistory(for conversation: Conversation) {
		guard chatHistoryIsAvailable(for: conversation) else { return }
		let key = conversation.uniqueIdentifier
		if chatHistory.gaps[key] != nil, chatHistory.requests.request(for: key)?.isGapFill != true {
			conversation.presentation?.noteMissingServerHistory(.missing)
		}
		requestChatHistoryCatchUp(for: conversation)
	}

	/** Catches `conversation` up after it was joined or opened.

	 From the newest line known, by message identifier where the server takes
	 those and by time otherwise, `AFTER` pages arrive oldest first and are drawn
	 at the end like any replay. With nothing known, the latest page is asked
	 for. */
	private func requestChatHistoryCatchUp(for conversation: Conversation) {
		let known = ChatHistoryPosition(
			messageIdentifier: conversation.presentation?.newestMessageIdentifier(sentBy: { _ in true }),
			time: newestKnownServerTimestamp(for: conversation)
		)
		if let pending = chatHistory.requests.request(for: conversation.uniqueIdentifier) {
			/* A scroll-back page in flight keeps the slot: the catch-up would
			 answer to the same batch target, so the plain request goes out. */
			if pending.scrollBackRequest != nil {
				sendLatestChatHistory(to: conversation.name)
			}
			return
		}
		guard known.reference(support: chatHistoryReferenceSupport) != nil else {
			sendLatestChatHistory(to: conversation.name)
			return
		}
		let catchUp = ChatHistoryCatchUp(known: known, maximumPages: ChatHistoryPolicy.maximumPagingPages)
		startChatHistoryRequest(PendingChatHistoryRequest(
			kind: .catchUp(catchUp, next: catchUp.start()),
			conversation: conversation,
			connectionIdentifier: socket?.uniqueIdentifier
		))
	}

	/// The newest page of `target`, drawn like any replay. Nothing waits for it.
	func sendLatestChatHistory(to target: String) {
		let command = ChatHistoryCommand.latest(target: target, after: .unbounded, limit: chatHistoryRequestLimit())
		guard let arguments = chatHistoryArguments(command) else { return }
		send(.chathistory, arguments: arguments)
	}

	/// Whether `conversation` is missing messages a fill could load.
	func hasChatHistoryGap(in conversation: Conversation) -> Bool {
		chatHistory.gaps[conversation.uniqueIdentifier] != nil
	}

	/// A conversation has one gap: another one found is joined to it.
	func recordChatHistoryGap(_ gap: ChatHistoryGap, in conversation: Conversation) {
		let key = conversation.uniqueIdentifier
		chatHistory.gaps[key] = chatHistory.gaps[key]?.merged(with: gap) ?? gap
	}

	/** Asks for the messages a catch-up could not reach. The transcript stores
	 them and draws each between the lines it falls between, by server time,
	 rather than at the end. Reports whether a fill started. */
	@discardableResult
	func fillChatHistoryGap(in conversation: Conversation) -> Bool {
		guard let gap = chatHistory.gaps[conversation.uniqueIdentifier], chatHistoryIsAvailable(for: conversation)
		else { return false }
		let fill = ChatHistoryGapFill(gap: gap, maximumPages: ChatHistoryPolicy.maximumPagingPages)
		let started = startChatHistoryRequest(PendingChatHistoryRequest(
			kind: .gapFill(fill, next: fill.start()),
			conversation: conversation,
			connectionIdentifier: socket?.uniqueIdentifier
		))
		if started {
			conversation.presentation?.noteMissingServerHistory(.loading)
		}
		return started
	}

	/** Asks the server for the messages around `identifier`, stores them, and
	 reports whether the page arrived. Nothing is asked for where the server
	 does not look messages up by identifier, or while other history is being
	 fetched for the conversation. */
	func requestMessageContext(identifier: String, in conversation: Conversation) async -> Bool {
		guard chatHistoryIsAvailable(for: conversation) else { return false }
		return await withCheckedContinuation { continuation in
			let pending = PendingChatHistoryRequest(
				kind: .messageContext(identifier: identifier),
				conversation: conversation,
				connectionIdentifier: socket?.uniqueIdentifier
			)
			pending.awaitAnswer(continuation)
			if startChatHistoryRequest(pending) == false {
				pending.answer(false)
			}
		}
	}
}
