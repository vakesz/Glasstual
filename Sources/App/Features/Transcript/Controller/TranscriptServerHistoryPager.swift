// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The server's half of a transcript's older history: asking for the page
 before what the store holds, and taking in the answer.

 ``TranscriptHistoryLoader`` owns it and turns to it once the store has nothing
 older. */
final class TranscriptServerHistoryPager {
	private weak var host: (any TranscriptHistoryHost)?
	private weak var loader: TranscriptHistoryLoader?
	private let recovery: TranscriptHistoryRecovery
	private let scrollback: Scrollback

	/// Where this transcript stands with the server's own history. None of it is
	/// observable, so every change to it is mirrored into the banner state here.
	private(set) var handshake = ServerHistoryHandshake() {
		didSet {
			recovery.serverFailed = handshake.failed
			recovery.serverFailureReason = handshake.failed ? handshake.failureReason : nil
			recovery.serverRetryIsAvailable = retryIsAvailable
		}
	}

	init(
		host: (any TranscriptHistoryHost)?, loader: TranscriptHistoryLoader,
		recovery: TranscriptHistoryRecovery, scrollback: Scrollback
	) {
		self.host = host
		self.loader = loader
		self.recovery = recovery
		self.scrollback = scrollback
	}

	/// Asks for the page before the oldest line shown, unless the server has
	/// answered for it already.
	func requestPage() {
		guard let host,
		      let conversation = host.associatedConversation,
		      let session = host.associatedSession,
		      session.chatHistory.requests.isAvailable(for: conversation),
		      let oldestDate = host.backingView?.oldestDisplayedLine?.receivedAt,
		      handshake.canAsk(before: oldestDate, lineNumber: host.oldestLineNumber)
		else {
			return
		}
		let request = ServerHistoryRequest(id: UUID(), before: oldestDate, oldestLineNumber: host.oldestLineNumber,
		                                   messageIdentifier: host.backingView?.oldestDisplayedLine?.messageIdentifier)
		handshake.request = request
		if session.chatHistory.requests.requestPage(request, in: conversation, presentation: host) {
			handshake.noteAdmitted()
		} else {
			handshake.retire()
		}
	}

	func receive(_ outcome: ServerHistoryOutcome, for request: ServerHistoryRequest) {
		guard let host, !host.terminating, handshake.isCurrent(request) else { return }
		guard host.oldestLineNumber == request.oldestLineNumber,
		      host.backingView?.oldestDisplayedLine?.receivedAt == request.before
		else {
			handshake.retire()
			return
		}
		switch outcome {
		case let .page(lines, extent):
			handshake.noteAdmitted()
			guard !lines.isEmpty else {
				handshake.retire()
				handshake.noteAnswered(before: request.before, extent: extent, oldestCursor: request.before,
				                       lineNumber: request.oldestLineNumber, oldestLineNumber: request.oldestLineNumber)
				return
			}
			loader?.prepend(
				lines,
				before: request.oldestLineNumber,
				archivesForStorage: true
			) { [weak self] accepted, entries in
				self?.takeIn(lines, extent: extent, for: request, accepted: accepted, entries: entries)
			}
		case let .failed(reason):
			handshake.noteFailed(reason: reason)
		case .cancelled:
			handshake.retire(forgettingAnsweredCursor: true)
		}
	}

	/// Stores the lines of a page the view accepted, and notes what the page
	/// says about asking again.
	private func takeIn(
		_ lines: [ChatLine], extent: ServerHistoryPageExtent, for request: ServerHistoryRequest,
		accepted: [String], entries: [ScrollbackEntry]
	) {
		guard let host, handshake.isCurrent(request) else { return }
		handshake.retire(forgettingAnsweredCursor: true)
		guard !accepted.isEmpty else { return }
		let acceptedIdentifiers = Set(accepted)
		for (line, entry) in zip(lines, entries) where acceptedIdentifiers.contains(line.uniqueIdentifier) {
			scrollback.writeNewEntry(entry, for: line)
		}
		// The local store was already exhausted before this older server page.
		loader?.noteStoreExhausted()
		if accepted.count == Set(lines.map(\.uniqueIdentifier)).count {
			handshake.noteAnswered(
				before: request.before,
				extent: extent,
				oldestCursor: host.backingView?.oldestDisplayedLine?.receivedAt,
				lineNumber: request.oldestLineNumber, oldestLineNumber: host.oldestLineNumber
			)
		}
	}

	/** Whether Retry Server History has anything left to ask for.

	 A request already in flight is one answer; the other belongs to the session,
	 which retires the connection's server-history slot when an unlabeled request
	 times out, so the button is offered only while the session would act on it. */
	var retryIsAvailable: Bool {
		guard let host, !host.terminating, handshake.request == nil,
		      let session = host.associatedSession, let conversation = host.associatedConversation,
		      let oldest = host.backingView?.oldestDisplayedLine else { return false }
		let request = ServerHistoryRequest(id: UUID(), before: oldest.receivedAt, oldestLineNumber: oldest.lineNumber,
		                                   messageIdentifier: oldest.messageIdentifier)
		return session.chatHistory.requests.canRequestPage(in: conversation, request)
	}

	func retry() {
		guard retryIsAvailable else { return }
		handshake.forgetAnsweredCursors()
		requestPage()
	}

	/// Withdraws the request in flight and forgets what the server answered.
	func cancel() {
		if let retiredRequest = handshake.reset() {
			host?.associatedSession?.chatHistory.requests.cancel(retiredRequest)
		}
	}
}
