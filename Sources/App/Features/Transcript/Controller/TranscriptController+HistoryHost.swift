// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** What ``TranscriptHistoryLoader`` needs of the transcript it fills.

 The transcript keeps what live printing and history share: the render queue,
 the projection that holds lines printed during a replay, and the boundary
 between this session and the last one. The session takes a server page as
 answered only for the presentation its conversation is drawn into, so it is
 the host that asks for one and is told the outcome. */
protocol TranscriptHistoryHost: ServerHistoryPresenting {
	var associatedItem: ChatItem? { get }
	var associatedSession: ServerSession? { get }
	var associatedConversation: Conversation? { get }

	var terminating: Bool { get }
	var viewIsLoaded: Bool { get }
	var viewIsVisible: Bool { get }
	var backingView: TranscriptView? { get }
	@discardableResult
	func ensureBackingView() -> TranscriptView
	var oldestLineNumber: String? { get }
	var bufferPolicy: TranscriptBufferLimits { get }

	// The render queue, which live printing shares.

	var acceptsRenderJobs: Bool { get }
	func acceptsRenderGeneration(_ generation: Int) -> Bool
	@discardableResult
	func enqueueRenderJob<Output: Sendable>(
		isStandalone: Bool,
		cost: RenderCost,
		render: @escaping @Sendable @concurrent () async -> Output?,
		apply: @escaping @MainActor (Output) -> Void
	) -> Bool
	func drainRenderJobs() async
	func makeHistoryRenderContext() -> TranscriptRenderContext

	/// The row as it should be drawn now, with the updates that arrived since
	/// it was rendered.
	func applyingCurrentState(to input: TranscriptRow) -> TranscriptRow
	/// Drops the reactions kept for those of these messages no row carries.
	func forgetReactions(for identifiers: [String])
	func applyReloadedLines(_ results: [TranscriptRenderResult], isReload: Bool)

	/// Starts holding back the lines that are printed, and answers with the
	/// rendered lines the transcript has already.
	func beginHistoryReplay() -> [TranscriptRenderResult]
	/// Takes in what the initial read brought back, and answers with `results`
	/// carrying the marker where this session begins.
	func noteStoredHistory(
		_ scrollbackLines: [ChatLine], results: [TranscriptRenderResult], firstLoad: Bool
	) -> [TranscriptRenderResult]
	/// Hands over the lines printed since the replay last asked. When there are
	/// none the replay is over: the answer is empty and lines are drawn as they
	/// are printed again.
	func continueHistoryReplay() -> [TranscriptRenderResult]
	/// The reader has now seen the history this view loaded, if it is showing.
	func noteHistoryWasShown()
	/// Draws an unread boundary kept by time again, after lines went in between.
	func redrawTimedUnreadMarker()
}

extension TranscriptController: TranscriptHistoryHost {
	func receiveServerHistory(_ outcome: ServerHistoryOutcome, for request: ServerHistoryRequest) {
		history.server.receive(outcome, for: request)
	}

	/** The render context for lines that come back from history.

	 The same as a live line's, except that none of them fetches its inline
	 images on its own: every relaunch replays the stored page, and a preview
	 fetched for it asks the linked host again for a message the reader saw
	 days ago. */
	func makeHistoryRenderContext() -> TranscriptRenderContext {
		var context = makeRenderContext(includingMembers: true)
		context.inlineMediaEnabled = false
		return context
	}

	func applyReloadedLines(_ results: [TranscriptRenderResult], isReload: Bool) {
		guard results.isEmpty == false else {
			return
		}
		let lines = results.map { applyingCurrentState(to: $0.transcriptLine) }
		if isReload {
			backingView?.appendLines(lines)
		} else {
			backingView?.replaceLines(lines)
		}
		for result in results where result.processesInlineMedia {
			processInlineMedia(result.links, atLineNumber: result.lineNumber)
		}
	}

	func beginHistoryReplay() -> [TranscriptRenderResult] {
		transcriptProjection.beginReplay(displaying: backingView?.displayedLines ?? [])
	}

	func noteStoredHistory(
		_ scrollbackLines: [ChatLine], results inputResults: [TranscriptRenderResult], firstLoad: Bool
	) -> [TranscriptRenderResult] {
		var results = inputResults
		/* Only where nothing has been printed this session: every line this
		 process prints sets it, so anything newer than the stored page is
		 already there. */
		if lastLineStorage == nil {
			lastLineStorage = scrollbackLines.last
		}
		if firstLoad {
			let markerLineNumber = transcriptSessionBoundary.prepareInitialHistory(
				scrollbackLines,
				renderedLines: results
			)
			if let markerLineNumber,
			   let markerIndex = results.firstIndex(where: { $0.lineNumber == markerLineNumber })
			{
				markCurrentSession(on: &results[markerIndex])
			}
		}
		return results
	}

	func continueHistoryReplay() -> [TranscriptRenderResult] {
		let displayed = backingView?.displayedLineIdentifiers ?? []
		var pending = transcriptProjection.takePendingResults(displaying: displayed)
		if let pendingIndex = pending.firstIndex(where: { transcriptSessionBoundary.consumePendingMarker(for: $0) }) {
			markCurrentSession(on: &pending[pendingIndex])
		}
		if pending.isEmpty {
			_ = transcriptProjection.finishReplay(displaying: displayed)
			restoreTranscriptProjectionState()
		}
		return pending
	}

	func noteHistoryWasShown() {
		if viewIsVisible, let associatedItem {
			attachedWindow?.noteItemWasViewed(associatedItem)
		}
	}

	func redrawTimedUnreadMarker() {
		if case let .after(date) = transcriptProjection.mark {
			backingView?.setUnreadMarker(.after(date))
		}
	}

	private func markCurrentSession(on result: inout TranscriptRenderResult) {
		result.transcriptLine.markers.insert(
			.currentSession(String(localized: .Transcript.currentSession)),
			at: 0
		)
	}

	private func restoreTranscriptProjectionState() {
		for update in Array(transcriptProjection.deliveryUpdates.values) {
			applyDeliveryUpdate(update)
		}
		forgetRetiredProjectionMessages()
		forgetReactionsWithoutRows()
		for (identifier, merged) in reactions.all {
			backingView?.updateReactions(merged, messageIdentifier: identifier.rawValue)
		}
		restoreRedactions()
		if transcriptProjection.mark != .none {
			backingView?.setUnreadMarker(transcriptProjection.mark)
		}
	}
}
