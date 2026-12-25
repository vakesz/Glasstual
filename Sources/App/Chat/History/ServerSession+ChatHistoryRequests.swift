// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Sending a `CHATHISTORY` request, and every way it can end without a page:
 cancelled, timed out, refused, or cut off by the connection. */
extension ServerSession {
	/// Asks for one page older than what the transcript shows. Reports whether
	/// the request went out.
	@discardableResult
	func requestServerHistory(_ request: ServerHistoryRequest, in conversation: Conversation,
	                          presentation: (any ServerHistoryPresenting)? = nil) -> Bool
	{
		guard serverHistoryRequestIsAdmissible(for: conversation),
		      chatHistoryBeforeArguments(target: conversation.name, request: request) != nil else { return false }
		return startChatHistoryRequest(PendingChatHistoryRequest(
			kind: .scrollBack(request, presentation == nil ? .transcript : .presentation),
			conversation: conversation,
			connectionIdentifier: socket?.uniqueIdentifier,
			presentation: presentation
		))
	}

	/** Whether another `BEFORE` page can be asked for in this conversation.

	 A request the session gave up on without a label stays retired for the rest
	 of the connection: an unlabelled reply cannot be told apart from the late
	 answer to the request that timed out, so a retry would be answered by
	 whichever arrived first. The transcript asks this before it offers a Retry
	 the session would silently drop. */
	func canRetryServerHistory(for conversation: Conversation, request: ServerHistoryRequest? = nil) -> Bool {
		serverHistoryRequestIsAdmissible(for: conversation) && (request.map {
			chatHistoryBeforeArguments(target: conversation.name, request: $0) != nil
		} ?? supportInfo.chatHistorySupportsTimestamps)
	}

	private func serverHistoryRequestIsAdmissible(for conversation: Conversation) -> Bool {
		!isTerminating && chatHistoryIsAvailable(for: conversation)
			&& chatHistory.requests.request(for: conversation.uniqueIdentifier) == nil
			&& chatHistory.requests.scrollBackCount < ChatHistoryPolicy.maximumPendingRequests
	}

	func cancelServerHistoryRequest(_ request: ServerHistoryRequest) {
		guard let pending = chatHistory.requests.scrollBack(withIdentifier: request.id) else { return }
		if pending.label != nil {
			finishServerHistory(pending, outcome: .cancelled)
		} else {
			pending.retire()
		}
	}

	/// Ends a scroll-back request and tells the view that asked. Reports
	/// whether it was still waited for.
	@discardableResult
	func finishServerHistory(_ pending: PendingChatHistoryRequest, outcome: ServerHistoryOutcome) -> Bool {
		guard let request = pending.scrollBackRequest, chatHistory.requests.remove(pending) else { return false }
		pending.stopTimeout()
		pending.presentation?.receiveServerHistory(outcome, for: request)
		return true
	}

	// MARK: - Sending

	/// Takes the slot of `pending` and sends it. Reports whether it went out.
	@discardableResult
	func startChatHistoryRequest(_ pending: PendingChatHistoryRequest) -> Bool {
		guard chatHistory.requests.register(pending) else { return false }
		guard sendChatHistoryRequest(pending) else {
			chatHistory.requests.remove(pending)
			return false
		}
		return true
	}

	/// Sends the page `pending` wants now, under a new label. Answers `false`
	/// when the server cannot be asked for it.
	func sendChatHistoryRequest(_ pending: PendingChatHistoryRequest) -> Bool {
		guard let arguments = chatHistoryArguments(for: pending) else { return false }
		let label = labeledResponseTrackingEnabled() ? ChatHistoryPolicy.requestLabelPrefix + UUID().uuidString : nil
		let timer = SessionTimer.once(after: ChatHistoryPolicy.requestTimeout) { [weak self, weak pending] in
			guard let self, let pending else { return }
			timeoutChatHistoryRequest(pending)
		}
		pending.noteSent(arguments, label: label, timeoutTimer: timer)
		sendCommand(.chathistory, arguments: arguments, tags: label.map { ["label": $0] })
		return true
	}

	private func chatHistoryArguments(for pending: PendingChatHistoryRequest) -> [String]? {
		if case let .targets(_, from, to, limit) = pending.kind {
			/* The bounds are always times, whatever the server takes elsewhere. */
			return try? ChatHistoryCommand.targets(from: from, to: to, limit: limit)
				.arguments(support: ChatHistoryReferenceSupport())
		}
		guard let target = pending.conversation?.name else { return nil }
		switch pending.kind {
		case let .scrollBack(request, _):
			return chatHistoryBeforeArguments(target: target, request: request)
		case let .catchUp(_, page), let .gapFill(_, page):
			return page.command(target: target, limit: chatHistoryRequestLimit(), support: chatHistoryReferenceSupport)
				.flatMap(chatHistoryArguments)
		case let .messageContext(identifier):
			return chatHistoryArguments(.around(target: target, .messageIdentifier(identifier), limit: chatHistoryRequestLimit()))
		case .targets:
			return nil
		}
	}

	/// The parameters of `command` as this server takes them, or `nil` when it
	/// cannot be asked here.
	func chatHistoryArguments(_ command: ChatHistoryCommand) -> [String]? {
		try? command.arguments(support: chatHistoryReferenceSupport)
	}

	/// A scroll-back page: before the oldest line's message identifier where
	/// the server takes those, and before its time otherwise.
	func chatHistoryBeforeArguments(target: String, request: ServerHistoryRequest) -> [String]? {
		let limit = ChatHistoryLimit.clamp(
			request.limit ?? ChatHistoryPolicy.defaultRequestLimit,
			serverMaximum: supportInfo.chatHistoryMaximumLines
		)
		return ChatHistoryPosition(messageIdentifier: request.messageIdentifier, time: request.before)
			.reference(support: chatHistoryReferenceSupport)
			.flatMap { chatHistoryArguments(.before(target: target, $0, limit: limit)) }
	}

	// MARK: - Failure

	func timeoutChatHistoryRequest(_ pending: PendingChatHistoryRequest) {
		guard chatHistory.requests.contains(pending) else { return }
		guard let request = pending.scrollBackRequest, pending.label == nil, pending.conversation != nil else {
			failChatHistoryRequest(pending, code: nil, reason: nil)
			return
		}
		pending.presentation?.receiveServerHistory(.failed(reason: nil), for: request)
		pending.retire()
	}

	/** Ends a request the server refused, never answered, or answered in part.

	 `code` is the FAIL's, if there was one. `INVALID_MSGREFTYPE` for a message
	 identifier means the server does not take them after all, whatever
	 `MSGREFTYPES` said: the same page is asked for once more by time, and
	 identifiers are not used again on this connection. */
	func failChatHistoryRequest(_ pending: PendingChatHistoryRequest, code: String?, reason: String?) {
		if code == "INVALID_MSGREFTYPE", pending.usesMessageIdentifier {
			chatHistory.refusesMessageIdentifiers = true
			if sendChatHistoryRequest(pending) {
				return
			}
		}
		if pending.scrollBackRequest != nil {
			finishServerHistory(pending, outcome: pending.conversation == nil ? .cancelled : .failed(reason: reason))
			return
		}
		guard chatHistory.requests.remove(pending) else { return }
		pending.stopTimeout()
		switch pending.kind {
		case .scrollBack:
			break
		case let .catchUp(catchUp, _):
			guard let conversation = pending.conversation else { return }
			/* These say there is no history here to ask for, not that some of
			 it is missing. */
			if code == "INVALID_TARGET" || code == "INVALID_PARAMS" {
				chatHistory.failedTargets.insert(supportInfo.casefoldString(conversation.name))
				return
			}
			recordChatHistoryGap(catchUp.remainingGap, in: conversation)
			conversation.presentation?.noteMissingServerHistory(.failed(reason: reason))
		case .gapFill:
			pending.conversation?.presentation?.noteMissingServerHistory(.failed(reason: reason))
		case .messageContext:
			pending.answer(false)
		case let .targets(purpose, _, _, _):
			/* A server that never answered may answer next time. */
			guard code != nil || reason != nil else { return }
			chatHistory.refusesTargets = true
			if case .command = purpose {
				printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsRefused(reason ?? "")))
			}
		}
	}

	/// Takes in a FAIL, or a labelled error numeric, about chat history.
	/// Reports whether it should be printed.
	func noteChatHistoryFailure(_ message: Message) -> Bool {
		let label = message.messageTags?["label"] ?? message.parentBatchMessage?.labeledResponseBatch?.labeledDelivery.label
		let target = message.params.dropFirst(2).dropLast().first(where: { findConversation($0) != nil })
		let conversation = target.flatMap(findConversation)
		if let pending = chatHistory.requests.failed(
			label: label,
			conversation: conversation?.uniqueIdentifier,
			subcommand: message.param(at: 2).uppercased()
		) {
			failChatHistoryRequest(pending, code: message.param(at: 1), reason: message.params.last)
			return true
		}
		if label?.hasPrefix(ChatHistoryPolicy.requestLabelPrefix) == true {
			return false
		}
		guard label == nil, let target, let conversation,
		      chatHistory.requests.request(for: conversation.uniqueIdentifier) == nil else { return true }
		if message.param(at: 1) == "INVALID_MSGREFTYPE" {
			chatHistory.refusesMessageIdentifiers = true
			return true
		}
		return chatHistory.failedTargets.insert(supportInfo.casefoldString(target)).inserted
	}

	/** Ends everything that was asked for on a connection that is gone.

	 Known gaps stay, without their banner: nothing can be loaded until the next
	 connection offers history, and ``requestChatHistory(for:)`` shows it then. */
	func resetChatHistoryState() {
		for pending in chatHistory.requests.removeAll() {
			pending.stopTimeout()
			pending.answer(false)
			if let request = pending.scrollBackRequest {
				pending.presentation?.receiveServerHistory(.cancelled, for: request)
			}
		}
		chatHistory.prependConversation = nil
		chatHistory.prependedLines = nil
		chatHistory.failedTargets.removeAll()
		chatHistory.refusesMessageIdentifiers = false
		chatHistory.refusesTargets = false
		chatHistory.targetsSweepTimer?.stop()
		chatHistory.targetsSweepTimer = nil

		let open = Dictionary(conversationList.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
		chatHistory.gaps = chatHistory.gaps.filter { open[$0.key] != nil }
		for key in chatHistory.gaps.keys {
			open[key]?.presentation?.noteMissingServerHistory(.none)
		}

		readMarkers.sentDates.removeAll()
		readMarkers.pendingConversations.removeAll()
		readMarkers.timer.stop()
	}
}
