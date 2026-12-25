// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A `CHATHISTORY` request waiting for its batch.
final class PendingChatHistoryRequest {
	/// Why a `TARGETS` request was made.
	enum TargetsReason: Equatable {
		/// After registration: opens up to the automatic cap and lists the rest.
		case automatic
		/// `/chathistory targets`: lists every target and opens up to `limit`.
		case command(limit: Int)
	}

	enum Kind {
		/// A page above what the transcript shows.
		case scrollBack(ServerHistoryRequest, ServerHistoryDelivery)
		/// `next` is the page in flight.
		case catchUp(ChatHistoryCatchUp, next: ChatHistoryPageRequest)
		case gapFill(ChatHistoryGapFill, next: ChatHistoryPageRequest)
		/// One `AROUND` page for a message the transcript is looking for.
		case messageContext(identifier: String)
		/// The conversations active in a period; it belongs to no conversation.
		case targets(TargetsReason, from: Date, to: Date, limit: UInt)
	}

	var kind: Kind
	let connectionIdentifier: String?
	weak var conversation: Conversation?
	/// Learns what became of a scroll-back page asked for by a view.
	weak var presentation: (any ServerHistoryPresenting)?

	/** Where a scroll-back goes on from after a page of events with nothing to
	 show, such as ones the settings hide. The view asked for lines, and a page
	 without any would tell it to stop asking. */
	private(set) var continuesBefore: ChatHistoryPosition?
	private var emptyPageCount = 0

	/// The label of the request in flight, or `nil` without labelled responses.
	private(set) var label: String?
	/// The `CHATHISTORY` subcommand in flight, which a FAIL names.
	private(set) var subcommand = ""
	/// Whether the request in flight names a message by its identifier.
	private(set) var usesMessageIdentifier = false
	/** Set on a scroll-back request that was given up without a label.

	 Its late answer cannot be told apart from the answer to a second request,
	 so it keeps its slot, and no other is made, until its batch or its FAIL
	 arrives or the connection resets. */
	private(set) var isRetired = false
	private(set) var timeoutTimer: SessionTimer?
	/// Learns whether an `AROUND` page arrived. Taken when it is answered, so it
	/// is answered once whichever path ends the request first.
	private var continuation: CheckedContinuation<Bool, Never>?

	init(
		kind: Kind,
		conversation: Conversation?,
		connectionIdentifier: String?,
		presentation: (any ServerHistoryPresenting)? = nil
	) {
		self.kind = kind
		self.conversation = conversation
		self.connectionIdentifier = connectionIdentifier
		self.presentation = presentation
	}

	isolated deinit {
		timeoutTimer?.stop()
		answer(false)
	}

	/// Notes what went on the wire and starts the clock on its answer.
	func noteSent(_ arguments: [String], label: String?, timeoutTimer: SessionTimer) {
		self.label = label
		subcommand = arguments.first ?? ""
		usesMessageIdentifier = arguments.dropFirst(2).contains { $0.hasPrefix("msgid=") }
		self.timeoutTimer?.stop()
		self.timeoutTimer = timeoutTimer
	}

	/// Moves a scroll-back past a page with nothing to show. Reports whether
	/// there is anything new to ask for and pages left to ask for it with.
	func continueScrollBack(before position: ChatHistoryPosition) -> Bool {
		guard position != continuesBefore, emptyPageCount + 1 < ChatHistoryPolicy.maximumPagingPages else { return false }
		emptyPageCount += 1
		continuesBefore = position
		return true
	}

	func stopTimeout() {
		timeoutTimer?.stop()
		timeoutTimer = nil
	}

	func retire() {
		isRetired = true
		presentation = nil
		stopTimeout()
	}

	func awaitAnswer(_ continuation: CheckedContinuation<Bool, Never>) {
		self.continuation = continuation
	}

	func answer(_ arrived: Bool) {
		let pending = continuation
		continuation = nil
		pending?.resume(returning: arrived)
	}

	/// The scroll-back request this waits on, if it is one.
	var scrollBackRequest: ServerHistoryRequest? {
		if case let .scrollBack(request, _) = kind {
			return request
		}
		return nil
	}

	var isGapFill: Bool {
		if case .gapFill = kind {
			return true
		}
		return false
	}

	/// Whether the page's lines are collected instead of drawn at the end:
	/// they are older than what the transcript shows there.
	var collectsLines: Bool {
		switch kind {
		case .scrollBack, .gapFill, .messageContext: true
		case .catchUp, .targets: false
		}
	}
}
