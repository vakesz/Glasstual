// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The server's chat history: catching conversations up, filling the gaps a
 catch-up left, finding the direct conversations that had messages while the
 session was away, and drawing the pages that arrive.

 ``requests`` holds what was asked for. A page answers the request its batch
 was matched to while it opened, and its lines go to whoever asked. */
final class ChatHistoryCoordinator: ConnectionScoped {
	/// The page being replayed, when its lines are handed over instead of drawn
	/// at the end.
	private struct CollectedPage {
		let conversation: Conversation
		var lines: [ChatLine] = []
	}

	private(set) weak var host: (any ChatHistoryHost)?
	let requests: ChatHistoryRequests
	private var collectedPage: CollectedPage?
	/// Delays the automatic sweep after registration, so the catch-ups the
	/// autojoin starts go first.
	private var targetsSweepTimer: SessionTimer?
	/// Where to catch up from, by conversation identity, once the scroll-back
	/// page that has the slot arrived.
	private var waitingCatchUps: [String: ChatHistoryPosition] = [:]

	init(host: any ChatHistoryHost & ChatHistoryRequestHost) {
		self.host = host
		requests = ChatHistoryRequests(host: host)
		requests.scrollBackDidEnd = { [weak self] in self?.startWaitingCatchUp(for: $0) }
	}

	/// Takes in a line printed in `conversation` while a page is collected for
	/// it. Reports whether it was, and so must not be drawn at the end.
	func collect(_ line: ChatLine, printedIn conversation: Conversation) -> Bool {
		guard collectedPage?.conversation === conversation else { return false }
		collectedPage?.lines.append(line)
		return true
	}

	// MARK: - Connection events

	/// Ends everything that was asked for on a connection that is gone.
	func connectionDidReset() {
		requests.endAll()
		for conversation in host?.conversationList ?? [] {
			if let known = waitingCatchUps[conversation.uniqueIdentifier] {
				requests.recordGap(ChatHistoryCatchUp(known: known).remainingGap, in: conversation)
			}
		}
		waitingCatchUps.removeAll()
		collectedPage = nil
		targetsSweepTimer?.stop()
		targetsSweepTimer = nil
		requests.forgetRefusals()
	}

	// MARK: - Catching up

	/// Asks for what `conversation` missed, and offers the gap an earlier
	/// catch-up left in it.
	func catchUp(_ conversation: Conversation) {
		guard let host, requests.isAvailable(for: conversation) else { return }
		let key = conversation.uniqueIdentifier
		let known = ChatHistoryPosition(
			messageIdentifier: conversation.presentation?.newestMessageIdentifier(sentBy: { _ in true }),
			time: newestKnownServerTimestamp(for: conversation, on: host)
		)
		if let gap = requests.gaps[key], requests.request(for: key)?.isGapFill != true {
			if requests.request(for: key) == nil, gap.isCovered(byCatchingUpFrom: known) {
				requests.replaceGap(with: nil, in: conversation)
				conversation.presentation?.noteMissingServerHistory(.none)
			} else {
				conversation.presentation?.noteMissingServerHistory(.missing)
			}
		}
		requestCatchUp(for: conversation, from: known, on: host)
	}

	/** Catches `conversation` up after it was joined or opened.

	 From the newest line known, by message identifier where the server takes
	 those and by time otherwise, `AFTER` pages arrive oldest first and are drawn
	 at the end like any replay. With nothing known, the latest page is asked
	 for. */
	private func requestCatchUp(
		for conversation: Conversation, from known: ChatHistoryPosition, on host: any ChatHistoryHost
	) {
		if let pending = requests.request(for: conversation.uniqueIdentifier) {
			/* A scroll-back page in flight keeps the slot, because the catch-up
			 would answer to the same batch target. It goes after that page, and
			 from the line that is the newest now. */
			guard pending.scrollBackRequest != nil else { return }
			if pending.isRetired {
				/* Nothing says when that slot is free again, so the newest page is
				 all that can be asked for. What lies before it is a gap. */
				if known.reference(support: requests.referenceSupport) != nil {
					requests.recordGap(ChatHistoryCatchUp(known: known).remainingGap, in: conversation)
					conversation.presentation?.noteMissingServerHistory(.missing)
				}
				sendLatest(to: conversation.name, on: host)
			} else if waitingCatchUps[conversation.uniqueIdentifier] == nil {
				waitingCatchUps[conversation.uniqueIdentifier] = known
			}
			return
		}
		guard known.reference(support: requests.referenceSupport) != nil else {
			sendLatest(to: conversation.name, on: host)
			return
		}
		let catchUp = ChatHistoryCatchUp(known: known, maximumPages: ChatHistoryPolicy.maximumPagingPages)
		requests.start(.catchUp(catchUp, next: catchUp.start()), for: conversation)
	}

	private func startWaitingCatchUp(for conversation: Conversation) {
		guard let known = waitingCatchUps.removeValue(forKey: conversation.uniqueIdentifier),
		      let host, requests.isAvailable(for: conversation) else { return }
		requestCatchUp(for: conversation, from: known, on: host)
	}

	private func newestKnownServerTimestamp(for conversation: Conversation, on host: any ChatHistoryHost) -> Date? {
		let viewDate = conversation.lastLine?.serverTimestamp
		let storeDate = host.environment.services.scrollback.duplicates
			.newestReadMarkerTimestamp(forView: conversation.uniqueIdentifier)
		return [viewDate, storeDate].compactMap(\.self).max()
	}

	/// The newest page of `target`, drawn like any replay. Nothing waits for it.
	private func sendLatest(to target: String, on host: any ChatHistoryHost) {
		let command = ChatHistoryCommand.latest(target: target, after: .unbounded, limit: requests.pageLimit())
		guard let arguments = requests.arguments(for: command) else { return }
		host.send(.chathistory, arguments: arguments)
	}

	/** Asks for the messages a catch-up could not reach. The transcript stores
	 them and draws each between the lines it falls between, by server time,
	 rather than at the end. Reports whether a fill started. */
	@discardableResult
	func fillGap(in conversation: Conversation) -> Bool {
		guard let gap = requests.gaps[conversation.uniqueIdentifier], requests.isAvailable(for: conversation)
		else { return false }
		let fill = ChatHistoryGapFill(gap: gap, maximumPages: ChatHistoryPolicy.maximumPagingPages)
		let started = requests.start(.gapFill(fill, next: fill.start()), for: conversation)
		if started {
			conversation.presentation?.noteMissingServerHistory(.loading)
		}
		return started
	}
}

// MARK: - Missed direct messages

/** Direct conversations that had messages while the session was away.

 A message from someone with no open conversation is in the server's history
 but nothing asks for it, because history is fetched per conversation. One
 `TARGETS` request after registration lists the conversations active since the
 session last saw a message, and the latest page of each new direct one is
 asked for. The page arrives as ordinary private messages, so the address
 book's ignore rules judge each sender by its real hostmask, and a conversation
 opens, unselected, only for messages that pass them. */
extension ChatHistoryCoordinator {
	/// Whether the automatic sweep applies to this connection.
	var discoversMissedDirectMessages: Bool {
		guard let host else { return false }
		return host.environment.settings.requestChatHistory && host.environment.settings.discoverMissedDirectMessages
			&& host.isCapabilityEnabled(.chatHistory) && host.newestSeenServerTime > 0
			&& requests.refusesTargets == false
			/* An unbound bouncer account connection lists networks, not
			 conversations; each network connection sweeps for itself. */
			&& (host.isCapabilityEnabled(.bouncerNetworks) == false || host.isBouncerNetwork)
	}

	/// Schedules the sweep shortly after registration, so the catch-ups the
	/// autojoin starts go out first.
	func scheduleTargetsSweep() {
		targetsSweepTimer?.stop()
		guard discoversMissedDirectMessages else { return }
		targetsSweepTimer = SessionTimer.once(after: 2) { [weak self] in
			guard let self, let host, host.isLoggedIn, discoversMissedDirectMessages else { return }
			requestTargets(since: Date(timeIntervalSince1970: host.newestSeenServerTime), reason: .automatic)
		}
	}

	/** Asks for the conversations active since `since`.

	 The bounds go newest first — BETWEEN semantics — so a server that cuts
	 the list at the limit keeps the most recently active. Both are moved
	 outwards a little for clock skew. */
	@discardableResult
	func requestTargets(
		since: Date,
		reason: PendingChatHistoryRequest.TargetsReason,
		limit requested: UInt? = nil
	) -> Bool {
		guard let host, host.isLoggedIn, host.isCapabilityEnabled(.chatHistory) else { return false }
		return requests.start(
			.targets(
				reason,
				from: Date().addingTimeInterval(ChatHistoryTargetsPolicy.timestampFuzz),
				to: since.addingTimeInterval(-ChatHistoryTargetsPolicy.timestampFuzz),
				limit: requests.pageLimit(requested ?? ChatHistoryTargetsPolicy.requestLimit)
			),
			for: nil
		)
	}

	/** A `draft/chathistory-targets` batch: the conversations it lists, opened
	 or listed as the sweep that asked for them wants. A batch nothing asked
	 for is dropped. */
	func receiveTargets(_ batch: MessageBatch, contents: MessageBatch) {
		guard let host else { return }
		defer { host.batchMessages.dequeueEntry(contents) }
		guard let pending = requests.takeRequest(answeredBy: batch),
		      case let .targets(reason, _, _, _) = pending.kind, requests.remove(pending)
		else { return }
		pending.stopTimeout()

		let targets = contents.queuedMessages
			.filter {
				$0.remoteCommand == .chathistory
					&& host.batchMessage(ofKind: .chatHistoryTargets, containing: $0) === batch
			}
			.compactMap { ChatHistoryTarget(parameters: $0.params) }
		let cap = switch reason {
		case .automatic: ChatHistoryTargetsPolicy.maximumDiscoveredConversations
		case let .command(limit): limit
		}
		let found = ChatHistoryTargetsPolicy.discovered(
			targets,
			isChannel: { host.supportInfo.isChannelName($0) },
			isSelf: { host.nicknameIsMyself($0) },
			/* Only a rule written against the nickname can be judged from a name
				alone. Rules on the host are applied to the messages themselves. */
			isIgnored: { host.findAddressBookEntry(forHostmask: "\($0)!*@*")?.ignorePrivateMessages == true },
			hasConversation: { host.findConversation($0) != nil },
			cap: cap
		)
		for name in found.open {
			sendLatest(to: name, on: host)
		}

		switch reason {
		case .automatic:
			if found.overflow.isEmpty == false {
				host.printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsOverflow(
					found.overflow.joined(separator: ", ")
				)))
			}
		case .command:
			printTargets(targets, opened: found.open.count, on: host)
		}
	}

	private func printTargets(_ targets: [ChatHistoryTarget], opened: Int, on host: any ChatHistoryHost) {
		guard targets.isEmpty == false else {
			host.printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsNone))
			return
		}
		for target in targets {
			host.printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsLine(
				target.name,
				target.latest.formatted(date: .abbreviated, time: .shortened)
			)))
		}
		if opened > 0 {
			host.printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsOpened(opened)))
		}
	}
}

// MARK: - Pages

extension ChatHistoryCoordinator {
	/// Notes which request a batch answers, while it opens.
	func batchDidOpen(_ batch: MessageBatch) {
		guard let host else { return }
		requests.associate(batch) { host.batchMessages.queuedEntry(withBatchToken: $0) != nil }
	}

	/** Replays a page of history and moves the request it answers on.

	 A page nothing asked for, or that a catch-up asked for, is processed like any
	 replay, so its lines are drawn at the end. The others hold lines older than
	 that end, which are collected and handed over. A page whose request is gone
	 is dropped: whatever it would have been drawn into has moved on.

	 `contents` is the batch that holds the messages: the page itself, or the
	 labelled response it arrived in. */
	func replay(_ batch: MessageBatch, contents: MessageBatch) {
		guard let host else { return }
		let pending = requests.takeRequest(answeredBy: batch)
		if let pending {
			guard requests.contains(pending), requests.isAnswer(batch, to: pending) else {
				abandon(pending)
				host.batchMessages.dequeueEntry(contents)
				return
			}
			pending.stopTimeout()
			if pending.collectsLines {
				collectedPage = pending.conversation.map { CollectedPage(conversation: $0) }
			}
		} else if batch.labeledResponseBatch?.labeledDelivery.label?.hasPrefix(ChatHistoryPolicy.requestLabelPrefix) == true {
			host.batchMessages.dequeueEntry(contents)
			return
		}

		let isIncomplete = contents.labeledDelivery.outcome == .failed || host.batchMessages.queuedEntries.values.contains {
			$0.rootBatch === contents && $0.batchIsOpen
		}
		let page = process(batch, contents: contents, on: host)
		guard let pending else { return }
		var lines: [ChatLine] = []
		if pending.collectsLines {
			/* A reaction follows its message in the page, and nothing holds the
			 message yet to take it. */
			let scrollback = host.environment.services.scrollback
			lines = collectedPage.map { page in
				page.lines.map { scrollback.applyingPendingReactions(to: $0, inView: page.conversation.uniqueIdentifier) }
			} ?? []
			collectedPage = nil
		}
		receive(page, lines: lines, isIncomplete: isIncomplete, for: pending)
	}

	/// Processes the messages of `contents`, and describes the part of them
	/// that is the page itself.
	private func process(
		_ batch: MessageBatch,
		contents: MessageBatch,
		on host: any ChatHistoryHost
	) -> ChatHistoryPage {
		var page = ChatHistoryPage(isEnd: batch.openingMessage?.messageTags?[ChatHistoryPage.endTag] != nil)
		for queuedMessage in contents.queuedMessages {
			var message = queuedMessage
			if batch === contents || host.batchMessage(ofKind: .chatHistory, containing: message) === batch {
				if message.messageTags?[ChatHistoryPage.contextTag] == nil {
					page.positions.append(ChatHistoryPosition(
						messageIdentifier: message.messageIdentifier,
						time: message.receivedAt
					))
					page.holdsEvents = page.holdsEvents || message.remoteCommand?.isConversationEvent == true
				}
				guard !isDuplicate(message, on: host) else { continue }
				message.isReplayed = true
			}
			host.processIncomingMessage(message)
		}
		host.batchMessages.dequeueEntry(contents)
		return page
	}

	private func isDuplicate(_ message: Message, on host: any ChatHistoryHost) -> Bool {
		/* Not every event names its conversation, or its person the way a
		 message does. They are checked where they are printed. */
		guard message.remoteCommand?.isConversationEvent != true,
		      let conversation = host.conversation(forTargetedMessage: message) else { return false }
		let duplicates = host.environment.services.scrollback.duplicates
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

	private func receive(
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
		guard requests.contains(pending) else { return }
		guard isIncomplete == false else {
			requests.fail(pending, code: nil, reason: nil)
			return
		}

		switch pending.kind {
		case let .scrollBack(_, delivery):
			let isExhausted = page.isEnd || (pending.label != nil && page.positions.isEmpty)
			if lines.isEmpty, page.holdsEvents, isExhausted == false, let oldest = page.positions.first,
			   pending.continueScrollBack(before: oldest), requests.send(pending)
			{
				return
			}
			guard requests.finishScrollBack(
				pending, outcome: .page(lines: lines, extent: isExhausted ? .exhausted : .unknown)
			) else { return }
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
			requests.remove(pending)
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
			if requests.send(pending) == false {
				requests.fail(pending, code: nil, reason: nil)
			}
		case .finished:
			finishPaging(pending, remainingGap: nil)
		case let .finishedWithGap(gap):
			finishPaging(pending, remainingGap: gap)
		}
	}

	private func finishPaging(_ pending: PendingChatHistoryRequest, remainingGap: ChatHistoryGap?) {
		requests.remove(pending)
		guard let conversation = pending.conversation else { return }
		if pending.isGapFill {
			requests.replaceGap(with: remainingGap, in: conversation)
			conversation.presentation?.noteMissingServerHistory(remainingGap == nil ? .none : .missing)
		} else if let remainingGap {
			requests.recordGap(remainingGap, in: conversation)
			conversation.presentation?.noteMissingServerHistory(.missing)
		}
	}

	/// Lets go of a request whose page no longer has anywhere to go.
	private func abandon(_ pending: PendingChatHistoryRequest) {
		guard requests.contains(pending) else { return }
		if pending.scrollBackRequest != nil {
			requests.finishScrollBack(pending, outcome: .cancelled)
		} else {
			requests.fail(pending, code: nil, reason: nil)
		}
	}
}
