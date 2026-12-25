// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Finding the request a `chathistory` batch answers, and handing its lines to
/// whoever asked.
extension ServerSession {
	/// Notes which request a batch answers, while it opens.
	func associateServerHistoryRequest(with batch: MessageBatch) {
		let label = batch.labeledResponseBatch?.labeledDelivery.label
		let pending: PendingChatHistoryRequest?
		switch batch.kind {
		case .chatHistory:
			pending = chatHistory.requests.answered(
				byLabel: label,
				conversation: batch.batchParameters?.first.flatMap(findConversation)?.uniqueIdentifier,
				connection: socket?.uniqueIdentifier
			)
		case .chatHistoryTargets:
			pending = chatHistory.requests.answeredTargets(byLabel: label, connection: socket?.uniqueIdentifier)
		default:
			return
		}
		guard let pending else { return }
		chatHistory.requests.associate(pending, withBatch: batch.batchToken) {
			batchMessages.queuedEntry(withBatchToken: $0) != nil
		}
	}

	/** Whether the batch still answers the request that is waiting for it.

	 A page is only the answer while the connection, the conversation and — for a
	 request the transcript is waiting on — the presentation are all the ones the
	 request was made against. Anything else is a reply to a request that has
	 been superseded, and printing it would put another conversation's history
	 into this one. */
	private func batchStillAnswers(_ pending: PendingChatHistoryRequest, batch: MessageBatch) -> Bool {
		guard pending.isRetired == false,
		      let conversation = pending.conversation,
		      pending.connectionIdentifier == socket?.uniqueIdentifier
		else {
			return false
		}
		guard case let .scrollBack(_, delivery) = pending.kind else { return true }
		guard findConversation(conversation.name) === conversation,
		      supportInfo.casefoldString(batch.batchParameters?.first ?? "") == supportInfo.casefoldString(conversation.name)
		else {
			return false
		}
		guard delivery == .presentation else { return true }

		return pending.presentation != nil && conversation.presentation === pending.presentation
	}

	func replayChatHistoryBatch(_ batchMessage: MessageBatch) {
		replayChatHistoryBatch(batchMessage, contents: batchMessage)
	}

	/** Replays a page of history and moves the request it answers on.

	 A page nothing asked for, or that a catch-up asked for, is processed like any
	 replay, so its lines are drawn at the end. The others hold lines older than
	 that end, which are collected and handed over. A page whose request is gone
	 is dropped: whatever it would have been drawn into has moved on. */
	func replayChatHistoryBatch(_ batch: MessageBatch, contents: MessageBatch) {
		let pending = chatHistory.requests.takeRequest(answeredByBatch: batch.batchToken)
		if let pending {
			guard chatHistory.requests.contains(pending), batchStillAnswers(pending, batch: batch) else {
				abandonChatHistoryRequest(pending)
				batchMessages.dequeueEntry(contents)
				return
			}
			pending.stopTimeout()
			if pending.collectsLines {
				chatHistory.prependConversation = pending.conversation
				chatHistory.prependedLines = []
			}
		} else if batch.labeledResponseBatch?.labeledDelivery.label?.hasPrefix(ChatHistoryPolicy.requestLabelPrefix) == true {
			batchMessages.dequeueEntry(contents)
			return
		}

		let isIncomplete = contents.labeledDelivery.outcome == .failed || batchMessages.queuedEntries.values.contains {
			$0.rootBatch === contents && $0.batchIsOpen
		}
		let page = processChatHistoryPage(batch, contents: contents)
		guard let pending else { return }
		let lines = pending.collectsLines ? chatHistory.prependedLines ?? [] : []
		if pending.collectsLines {
			chatHistory.prependConversation = nil
			chatHistory.prependedLines = nil
		}
		receiveChatHistoryPage(page, lines: lines, isIncomplete: isIncomplete, for: pending)
	}

	/// Processes the messages of `contents`, and describes the part of them
	/// that is the page itself.
	private func processChatHistoryPage(_ batch: MessageBatch, contents: MessageBatch) -> ChatHistoryPage {
		var page = ChatHistoryPage(isEnd: batch.openingMessage?.messageTags?[ChatHistoryPage.endTag] != nil)
		for queuedMessage in contents.queuedMessages {
			var message = queuedMessage
			if batch === contents || batchMessage(ofKind: .chatHistory, containing: message) === batch {
				if message.messageTags?[ChatHistoryPage.contextTag] == nil {
					page.positions.append(ChatHistoryPosition(
						messageIdentifier: message.messageIdentifier,
						time: message.receivedAt
					))
				}
				guard !chatHistoryMessageIsDuplicate(message) else { continue }
				message.isReplayed = true
			}
			processIncomingMessage(message)
		}
		batchMessages.dequeueEntry(contents)
		return page
	}

	private func receiveChatHistoryPage(
		_ page: ChatHistoryPage,
		lines: [ChatLine],
		isIncomplete: Bool,
		for pending: PendingChatHistoryRequest
	) {
		let conversation = pending.conversation
		switch pending.kind {
		case .gapFill, .messageContext:
			/* What did arrive is worth keeping even when the rest did not. */
			if lines.isEmpty == false {
				conversation?.presentation?.archiveRecoveredChatLines(lines)
			}
		case .scrollBack, .catchUp, .targets:
			break
		}

		/* Anything the page's lines set off may have ended the request already —
		 a reset, a FAIL relayed inside the batch — and it is answered once. */
		guard chatHistory.requests.contains(pending) else { return }
		guard isIncomplete == false else {
			failChatHistoryRequest(pending, code: nil, reason: nil)
			return
		}

		switch pending.kind {
		case let .scrollBack(_, delivery):
			let isExhausted = page.isEnd || (pending.label != nil && page.positions.isEmpty)
			guard finishServerHistory(pending, outcome: .page(lines: lines, extent: isExhausted ? .exhausted : .unknown))
			else { return }
			if delivery == .transcript {
				conversation?.presentation?.prependEarlierChatLines(lines)
			}
		case var .catchUp(catchUp, _):
			let step = catchUp.receivedPage(page)
			perform(step, for: pending) { .catchUp(catchUp, next: $0) }
		case var .gapFill(fill, _):
			let step = fill.receivedPage(page)
			perform(step, for: pending) { .gapFill(fill, next: $0) }
		case .messageContext:
			chatHistory.requests.remove(pending)
			pending.answer(true)
		case .targets:
			break
		}
	}

	private func perform(
		_ step: ChatHistoryPagingStep,
		for pending: PendingChatHistoryRequest,
		asking kind: (ChatHistoryPageRequest) -> PendingChatHistoryRequest.Kind
	) {
		switch step {
		case let .send(page):
			pending.kind = kind(page)
			if sendChatHistoryRequest(pending) == false {
				failChatHistoryRequest(pending, code: nil, reason: nil)
			}
		case .finished:
			finishPaging(pending, remainingGap: nil)
		case let .finishedWithGap(gap):
			finishPaging(pending, remainingGap: gap)
		}
	}

	private func finishPaging(_ pending: PendingChatHistoryRequest, remainingGap: ChatHistoryGap?) {
		chatHistory.requests.remove(pending)
		guard let conversation = pending.conversation else { return }
		if pending.isGapFill {
			chatHistory.gaps[conversation.uniqueIdentifier] = remainingGap
			conversation.presentation?.noteMissingServerHistory(remainingGap == nil ? .none : .missing)
		} else if let remainingGap {
			recordChatHistoryGap(remainingGap, in: conversation)
			conversation.presentation?.noteMissingServerHistory(.missing)
		}
	}

	/// Lets go of a request whose page no longer has anywhere to go.
	private func abandonChatHistoryRequest(_ pending: PendingChatHistoryRequest) {
		guard chatHistory.requests.contains(pending) else { return }
		if pending.scrollBackRequest != nil {
			finishServerHistory(pending, outcome: .cancelled)
		} else {
			failChatHistoryRequest(pending, code: nil, reason: nil)
		}
	}

	func chatHistoryMessageIsDuplicate(_ message: Message) -> Bool {
		guard let conversation = conversation(forTargetedMessage: message) else { return false }
		let duplicates = Scrollback.shared.duplicates
		if let identifier = message.messageIdentifier, !identifier.isEmpty {
			return duplicates.containsMessageIdentifier(identifier, forView: conversation.uniqueIdentifier)
		}
		guard message.isReplayed, let text = message.params.last else { return false }
		return duplicates.containsLine(
			receivedAt: message.receivedAt,
			nickname: message.senderNickname,
			messageBody: text,
			forView: conversation.uniqueIdentifier
		)
	}
}
