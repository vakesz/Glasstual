// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** The `CHATHISTORY` requests of one session: whether history can be asked for,
 sending a request, and every way it can end without a page. It is cancelled,
 times out, is refused, or is cut off by the connection.

 ``ChatHistoryCoordinator`` decides what to ask for and takes the pages in. */
final class ChatHistoryRequests {
	private weak var host: (any ChatHistoryRequestHost)?
	private var state = ChatHistorySession()
	/// Told when a scroll-back page is no longer waited for, whatever ended it.
	var scrollBackDidEnd: ((Conversation) -> Void)?

	init(host: any ChatHistoryRequestHost) {
		self.host = host
	}

	/// Whether nothing is waited for.
	var isEmpty: Bool {
		state.requests.isEmpty
	}

	/// The request in the slot of the conversation with this identity.
	func request(for conversationIdentifier: String) -> PendingChatHistoryRequest? {
		state.requests.request(for: conversationIdentifier)
	}

	/// Whether `pending` is still waited for.
	func contains(_ pending: PendingChatHistoryRequest) -> Bool {
		state.requests.contains(pending)
	}

	/// Frees the slot of `pending`, and reports whether it still had one.
	@discardableResult
	func remove(_ pending: PendingChatHistoryRequest) -> Bool {
		state.requests.remove(pending)
	}

	/// Whether the server refused a message identifier on this connection.
	var refusesMessageIdentifiers: Bool {
		state.refusesMessageIdentifiers
	}

	/// Whether the server refused `TARGETS` on this connection.
	var refusesTargets: Bool {
		state.refusesTargets
	}

	// MARK: - What the server takes

	/// How many lines to ask for: `requested` or a page of the usual size, as
	/// far as the server allows.
	func pageLimit(_ requested: UInt? = nil) -> UInt {
		ChatHistoryLimit.clamp(
			requested ?? ChatHistoryPolicy.defaultRequestLimit,
			serverMaximum: host?.supportInfo.chatHistoryMaximumLines ?? 0
		)
	}

	/// The references the server takes: `MSGREFTYPES`, less message
	/// identifiers once it has refused one on this connection.
	var referenceSupport: ChatHistoryReferenceSupport {
		var support = host?.supportInfo.chatHistoryReferences ?? ChatHistoryReferenceSupport()
		if state.refusesMessageIdentifiers {
			support.messageIdentifiers = false
		}
		return support
	}

	func isAvailable(for conversation: Conversation) -> Bool {
		guard let host else { return false }
		let target = host.supportInfo.casefoldString(conversation.name)
		return ChatHistoryPolicy.canUseServerHistory(
			isLoggedIn: host.isLoggedIn,
			capabilityEnabled: host.environment.settings.requestChatHistory
				&& host.isCapabilityEnabled(.chatHistory),
			isConsole: conversation.isConsole,
			isDirectChat: conversation.isDirectChat,
			isZNCDirectConversation: conversation.isDirect && conversation.isDirectForZNCUser,
			targetFailed: state.failedTargets.contains(target)
		)
	}

	/// The parameters of `command` as this server takes them, or `nil` when it
	/// cannot be asked here.
	func arguments(for command: ChatHistoryCommand) -> [String]? {
		try? command.arguments(support: referenceSupport)
	}

	// MARK: - Scroll-back

	/// Asks for one page older than what the transcript shows. Reports whether
	/// the request went out.
	@discardableResult
	func requestPage(
		_ request: ServerHistoryRequest,
		in conversation: Conversation,
		presentation: (any ServerHistoryPresenting)? = nil
	) -> Bool {
		guard pageIsAdmissible(for: conversation),
		      beforeArguments(target: conversation.name, request: request) != nil else { return false }
		return start(
			.scrollBack(request, presentation == nil ? .transcript : .presentation),
			for: conversation,
			presentation: presentation
		)
	}

	/** Whether another `BEFORE` page can be asked for in this conversation.

	 A request the session gave up on without a label stays retired for the rest
	 of the connection: an unlabelled reply cannot be told apart from the late
	 answer to the request that timed out, so a retry would be answered by
	 whichever arrived first. The transcript asks this before it offers a Retry
	 the session would silently drop. */
	func canRequestPage(in conversation: Conversation, _ request: ServerHistoryRequest? = nil) -> Bool {
		pageIsAdmissible(for: conversation) && (request.map {
			beforeArguments(target: conversation.name, request: $0) != nil
		} ?? (host?.supportInfo.chatHistorySupportsTimestamps == true))
	}

	private func pageIsAdmissible(for conversation: Conversation) -> Bool {
		host?.isTerminating == false && isAvailable(for: conversation)
			&& state.requests.request(for: conversation.uniqueIdentifier) == nil
			&& state.requests.scrollBackCount < ChatHistoryPolicy.maximumPendingRequests
	}

	func cancel(_ request: ServerHistoryRequest) {
		guard let pending = state.requests.scrollBack(withIdentifier: request.id) else { return }
		if pending.label != nil {
			finishScrollBack(pending, outcome: .cancelled)
		} else {
			retire(pending)
		}
	}

	/// Gives up on a request that keeps its slot, because its answer could not
	/// be told from the next one's.
	private func retire(_ pending: PendingChatHistoryRequest) {
		pending.retire()
		pending.conversation.map { scrollBackDidEnd?($0) }
	}

	/// Ends a scroll-back request and tells the view that asked. Reports
	/// whether it was still waited for.
	@discardableResult
	func finishScrollBack(_ pending: PendingChatHistoryRequest, outcome: ServerHistoryOutcome) -> Bool {
		guard let request = pending.scrollBackRequest, state.requests.remove(pending) else { return false }
		pending.stopTimeout()
		pending.presentation?.receiveServerHistory(outcome, for: request)
		pending.conversation.map { scrollBackDidEnd?($0) }
		return true
	}

	// MARK: - Messages by identifier

	/** Asks the server for the messages around `identifier`, stores them, and
	 reports whether the page arrived. Nothing is asked for where the server
	 does not look messages up by identifier, or while other history is being
	 fetched for the conversation. */
	func requestMessageContext(identifier: String, in conversation: Conversation) async -> Bool {
		guard isAvailable(for: conversation) else { return false }
		return await withCheckedContinuation { continuation in
			let pending = PendingChatHistoryRequest(
				kind: .messageContext(identifier: identifier),
				conversation: conversation,
				connectionIdentifier: host?.connectionIdentifier
			)
			pending.awaitAnswer(continuation)
			if start(pending) == false {
				pending.answer(false)
			}
		}
	}

	// MARK: - Sending

	/// Asks for `kind` on the current connection. Reports whether it went out,
	/// which it does not while the conversation's slot is taken.
	@discardableResult
	func start(
		_ kind: PendingChatHistoryRequest.Kind,
		for conversation: Conversation?,
		presentation: (any ServerHistoryPresenting)? = nil
	) -> Bool {
		start(PendingChatHistoryRequest(
			kind: kind,
			conversation: conversation,
			connectionIdentifier: host?.connectionIdentifier,
			presentation: presentation
		))
	}

	private func start(_ pending: PendingChatHistoryRequest) -> Bool {
		guard state.requests.register(pending) else { return false }
		guard send(pending) else {
			state.requests.remove(pending)
			return false
		}
		return true
	}

	/// Sends the page `pending` wants now, under a new label. Answers `false`
	/// when the server cannot be asked for it.
	func send(_ pending: PendingChatHistoryRequest) -> Bool {
		guard let host, let arguments = arguments(for: pending) else { return false }
		let label = host.labeledResponseTrackingEnabled()
			? ChatHistoryPolicy.requestLabelPrefix + UUID().uuidString
			: nil
		let timer = SessionTimer.once(after: ChatHistoryPolicy.requestTimeout) { [weak self, weak pending] in
			guard let self, let pending else { return }
			didTimeOut(pending)
		}
		pending.noteSent(arguments, label: label, timeoutTimer: timer)
		host.sendCommand(.chathistory, arguments: arguments, tags: label.map { ["label": $0] })
		return true
	}

	private func arguments(for pending: PendingChatHistoryRequest) -> [String]? {
		if case let .targets(_, from, to, limit) = pending.kind {
			/* The bounds are always times, whatever the server takes elsewhere. */
			return try? ChatHistoryCommand.targets(from: from, to: to, limit: limit)
				.arguments(support: ChatHistoryReferenceSupport())
		}
		guard let target = pending.conversation?.name else { return nil }
		switch pending.kind {
		case let .scrollBack(request, _):
			return beforeArguments(target: target, request: request, position: pending.continuesBefore)
		case let .catchUp(_, page), let .gapFill(_, page):
			return page.command(target: target, limit: pageLimit(), support: referenceSupport)
				.flatMap { arguments(for: $0) }
		case let .messageContext(identifier):
			return arguments(for: .around(target: target, .messageIdentifier(identifier), limit: pageLimit()))
		case .targets:
			return nil
		}
	}

	/// A scroll-back page: before the oldest line's message identifier where
	/// the server takes those, and before its time otherwise. `position` is
	/// where an earlier page of the same request ended.
	private func beforeArguments(
		target: String, request: ServerHistoryRequest, position: ChatHistoryPosition? = nil
	) -> [String]? {
		(position ?? ChatHistoryPosition(messageIdentifier: request.messageIdentifier, time: request.before))
			.reference(support: referenceSupport)
			.flatMap { arguments(for: .before(target: target, $0, limit: pageLimit(request.limit))) }
	}

	// MARK: - Answers

	/// Notes which request a batch answers, while it opens. `isOpen` says
	/// whether the batch with a token still is.
	func associate(_ batch: MessageBatch, isOpen: (String) -> Bool) {
		guard let host else { return }
		let label = batch.labeledResponseBatch?.labeledDelivery.label
		let pending: PendingChatHistoryRequest?
		switch batch.kind {
		case .chatHistory:
			pending = state.requests.answered(
				byLabel: label,
				conversation: batch.batchParameters?.first.flatMap(host.findConversation)?.uniqueIdentifier,
				connection: host.connectionIdentifier
			)
		case .chatHistoryTargets:
			pending = state.requests.answeredTargets(byLabel: label, connection: host.connectionIdentifier)
		default:
			return
		}
		guard let pending else { return }
		state.requests.associate(pending, withBatch: batch.batchToken, isOpen: isOpen)
	}

	/// The request the closing batch was recorded as answering.
	func takeRequest(answeredBy batch: MessageBatch) -> PendingChatHistoryRequest? {
		state.requests.takeRequest(answeredByBatch: batch.batchToken)
	}

	/** Whether the batch still answers the request that is waiting for it.

	 A page is only the answer while the connection, the conversation and — for a
	 request the transcript is waiting on — the presentation are all the ones the
	 request was made against. Anything else is a reply to a request that has
	 been superseded, and printing it would put another conversation's history
	 into this one. */
	func isAnswer(_ batch: MessageBatch, to pending: PendingChatHistoryRequest) -> Bool {
		guard let host, pending.isRetired == false,
		      let conversation = pending.conversation,
		      pending.connectionIdentifier == host.connectionIdentifier
		else {
			return false
		}
		guard case let .scrollBack(_, delivery) = pending.kind else { return true }
		let supportInfo = host.supportInfo
		guard host.findConversation(conversation.name) === conversation,
		      supportInfo.casefoldString(batch.batchParameters?.first ?? "") == supportInfo.casefoldString(conversation.name)
		else {
			return false
		}
		guard delivery == .presentation else { return true }

		return pending.presentation != nil && conversation.presentation === pending.presentation
	}

	// MARK: - Failure

	func didTimeOut(_ pending: PendingChatHistoryRequest) {
		guard state.requests.contains(pending) else { return }
		guard let request = pending.scrollBackRequest, pending.label == nil, pending.conversation != nil else {
			fail(pending, code: nil, reason: nil)
			return
		}
		pending.presentation?.receiveServerHistory(.failed(reason: nil), for: request)
		retire(pending)
	}

	/** Ends a request the server refused, never answered, or answered in part.

	 `code` is the FAIL's, if there was one. `INVALID_MSGREFTYPE` for a message
	 identifier means the server does not take them after all, whatever
	 `MSGREFTYPES` said: the same page is asked for once more by time, and
	 identifiers are not used again on this connection.

	 A request is ended without a session too: a message context somebody
	 waits for is answered even when the session went away first. */
	func fail(_ pending: PendingChatHistoryRequest, code: String?, reason: String?) {
		if code == "INVALID_MSGREFTYPE", pending.usesMessageIdentifier {
			state.refusesMessageIdentifiers = true
			if send(pending) {
				return
			}
		}
		if pending.scrollBackRequest != nil {
			finishScrollBack(pending, outcome: pending.conversation == nil ? .cancelled : .failed(reason: reason))
			return
		}
		guard state.requests.remove(pending) else { return }
		pending.stopTimeout()
		switch pending.kind {
		case .scrollBack:
			break
		case let .catchUp(catchUp, _):
			guard let host, let conversation = pending.conversation else { return }
			/* These say there is no history here to ask for, not that some of
			 it is missing. */
			if code == "INVALID_TARGET" || code == "INVALID_PARAMS" {
				state.failedTargets.insert(host.supportInfo.casefoldString(conversation.name))
				return
			}
			recordGap(catchUp.remainingGap, in: conversation)
			conversation.presentation?.noteMissingServerHistory(.failed(reason: reason))
		case .gapFill:
			pending.conversation?.presentation?.noteMissingServerHistory(.failed(reason: reason))
		case .messageContext:
			pending.answer(false)
		case let .targets(purpose, _, _, _):
			/* A server that never answered may answer next time. */
			guard code != nil || reason != nil else { return }
			state.refusesTargets = true
			if case .command = purpose {
				host?.printDebugInformation(
					toConsole: String(localized: .ChatHistory.chatHistoryTargetsRefused(reason ?? ""))
				)
			}
		}
	}

	/// Takes in a FAIL, or a labelled error numeric, about chat history.
	/// Reports whether it should be printed.
	func receiveFailure(_ message: Message) -> Bool {
		guard let host else { return true }
		let label = message.messageTags?["label"] ?? message.parentBatchMessage?.labeledResponseBatch?.labeledDelivery.label
		let target = message.params.dropFirst(2).dropLast().first(where: { host.findConversation($0) != nil })
		let conversation = target.flatMap(host.findConversation)
		if let pending = state.requests.failed(
			label: label,
			conversation: conversation?.uniqueIdentifier,
			subcommand: message.param(at: 2).uppercased()
		) {
			fail(pending, code: message.param(at: 1), reason: message.params.last)
			return true
		}
		if label?.hasPrefix(ChatHistoryPolicy.requestLabelPrefix) == true {
			return false
		}
		guard label == nil, let target, let conversation,
		      state.requests.request(for: conversation.uniqueIdentifier) == nil else { return true }
		if message.param(at: 1) == "INVALID_MSGREFTYPE" {
			state.refusesMessageIdentifiers = true
			return true
		}
		return state.failedTargets.insert(host.supportInfo.casefoldString(target)).inserted
	}

	// MARK: - Gaps

	/// The messages known to be missing from a conversation, by its identity.
	var gaps: [String: ChatHistoryGap] {
		state.gaps
	}

	/// A conversation has one gap: another one found is joined to it.
	func recordGap(_ gap: ChatHistoryGap, in conversation: Conversation) {
		let key = conversation.uniqueIdentifier
		state.gaps[key] = state.gaps[key]?.merged(with: gap) ?? gap
	}

	/// Replaces the gap a fill was made for with what it left, if anything.
	func replaceGap(with remaining: ChatHistoryGap?, in conversation: Conversation) {
		state.gaps[conversation.uniqueIdentifier] = remaining
	}

	// MARK: - The end of a connection

	/// Ends everything that was asked for, and answers whoever waits for it.
	/// What a catch-up had still to fetch stays known as a gap: the next one
	/// starts from the newest line, which may have arrived in the meantime.
	func endAll() {
		for pending in state.requests.removeAll() {
			pending.stopTimeout()
			pending.answer(false)
			if case let .catchUp(catchUp, _) = pending.kind, let conversation = pending.conversation {
				recordGap(catchUp.remainingGap, in: conversation)
			}
			if let request = pending.scrollBackRequest {
				pending.presentation?.receiveServerHistory(.cancelled, for: request)
			}
		}
	}

	/** Forgets what the server refused.

	 Known gaps stay, without their banner: nothing can be loaded until the next
	 connection offers history, and the next catch-up shows it then. */
	func forgetRefusals() {
		state.failedTargets.removeAll()
		state.refusesMessageIdentifiers = false
		state.refusesTargets = false

		let open = Dictionary(
			(host?.conversationList ?? []).map { ($0.uniqueIdentifier, $0) },
			uniquingKeysWith: { first, _ in first }
		)
		state.gaps = state.gaps.filter { open[$0.key] != nil }
		for key in state.gaps.keys {
			open[key]?.presentation?.noteMissingServerHistory(.none)
		}
	}
}
