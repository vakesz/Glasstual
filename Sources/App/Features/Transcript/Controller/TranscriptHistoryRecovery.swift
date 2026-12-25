// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation
import SwiftUI

/** The state of one transcript's local history loads and recovery banner.

 One object per view, observed by ``TranscriptHistoryRecoveryView``: the
 loader records load phases and failures, and the banner presents them. Failures
 that belong to the database rather than to any one conversation are
 ``ScrollbackStorageRecovery``'s, which the banner composes with this. */
@MainActor
@Observable
final class TranscriptHistoryRecovery {
	private enum LoadPhase {
		case unloaded
		case loading(wasLoaded: Bool)
		case loaded
	}

	private enum OlderPagePhase {
		case idle
		case loading
	}

	private var loadPhase = LoadPhase.unloaded
	private var olderPagePhase = OlderPagePhase.idle
	private(set) var hasEverLoaded = false

	var isLoaded: Bool {
		switch loadPhase {
		case .loaded, .loading(wasLoaded: true): true
		case .unloaded, .loading(wasLoaded: false): false
		}
	}

	var isReloading: Bool {
		if case .loading = loadPhase {
			return true
		}

		return false
	}

	var isLoadingOlderPage: Bool {
		if case .loading = olderPagePhase {
			return true
		}

		return false
	}

	func beginReload() {
		loadPhase = .loading(wasLoaded: isLoaded)
	}

	func finishReload(succeeded: Bool) {
		loadPhase = succeeded ? .loaded : .unloaded
		hasEverLoaded = hasEverLoaded || succeeded
	}

	func cancelReload() {
		guard case let .loading(wasLoaded) = loadPhase else { return }
		loadPhase = wasLoaded ? .loaded : .unloaded
	}

	/// What part of the conversation the transcript shows.
	enum Position {
		/// The live end, where new lines are drawn as they arrive.
		case live
		/// A window of stored history. New lines are stored and not drawn, and
		/// the banner offers the way back.
		case window
	}

	private(set) var position = Position.live

	var isDetachedFromLive: Bool {
		position == .window
	}

	/// A window replaces whatever the view held, so a load that has not run yet
	/// has nothing left to add and must not run later on top of it. Coming back
	/// reads stored history as any later reload does.
	func showWindow() {
		position = .window
		hasEverLoaded = true
		if case .unloaded = loadPhase {
			loadPhase = .loaded
		}
	}

	/// The window is gone, and what the view shows next has yet to be read.
	func returnToLive() {
		position = .live
		loadPhase = .unloaded
	}

	/** Starts over for a transcript that was emptied: back at the live end, with
	 nothing loaded, nothing in flight and nothing to report.

	 ``hasEverLoaded`` stays, so the reload that follows is not a first load. */
	func reset() {
		returnToLive()
		olderPagePhase = .idle
		initialFailure = nil
		olderFailure = nil
		serverFailed = false
		serverFailureReason = nil
		missingServerHistory = .none
		unavailableMessageNotice = false
	}

	func beginOlderPage() {
		olderPagePhase = .loading
	}

	func endOlderPage() {
		olderPagePhase = .idle
	}

	var initialFailure: ScrollbackFetchFailure?
	var olderFailure: ScrollbackFetchFailure?
	var serverFailed = false
	var serverFailureReason: String?
	/// Mirrors ``TranscriptServerHistoryPager/retryIsAvailable``, which reads
	/// state SwiftUI does not observe; the pager refreshes it whenever
	/// that state moves.
	var serverRetryIsAvailable = false
	var isRetrying = false
	/// Whether the server holds messages a catch-up could not reach.
	var missingServerHistory = MissingServerHistoryState.none
	/// Set when a reply's original message could not be found, until dismissed.
	var unavailableMessageNotice = false

	/// What this view's own failure reads as, or nothing where its history
	/// loaded.
	var localMessage: String? {
		guard let failure = initialFailure ?? olderFailure else { return nil }
		if case let .read(reason) = failure {
			return reason
		}
		return PromptStrings.Logging.scrollbackFailureBody
	}
}

/** The banner a transcript draws over history it could not load.

 It composes the two halves that can fail: the view's own history
 (``TranscriptHistoryRecovery``, which only a controller has) and the database
 the whole process shares (``ScrollbackStorageRecovery``). A view's own failure
 is the more specific answer, so it is the one the banner leads with. */
struct TranscriptHistoryRecoveryView: View {
	let controller: TranscriptController?
	/// The history the window's transcripts keep, asked when none is showing.
	let scrollback: Scrollback

	var body: some View {
		let history = controller?.history.recovery
		let storage = controller?.storageRecovery ?? scrollback.recovery
		let message = history?.localMessage ?? storage.localMessage
		let isRetrying = history?.isRetrying ?? storage.isRetrying
		let serverFailed = history?.serverFailed ?? false
		VStack(spacing: 0) {
			if history?.isDetachedFromLive == true {
				TranscriptDetachedBanner { controller?.history.window.returnToLive() }
			}
			if let history, history.unavailableMessageNotice {
				TranscriptNoticeBanner(
					symbol: "questionmark.bubble",
					title: String(localized: .Transcript.originalMessageUnavailable),
					/* Dismissing changes nothing, so it is not drawn as the
						notice's action: a quiet button, as a Close is. */
					secondaryAction: .init(
						title: String(localized: .Transcript.dismissNotice),
						identifier: AccessibilityIdentifier.originalMessageDismiss,
						perform: { history.unavailableMessageNotice = false }
					),
					identifier: AccessibilityIdentifier.originalMessageBanner
				)
			}
			if let history, history.missingServerHistory != .none {
				TranscriptMissingHistoryBanner(state: history.missingServerHistory) {
					controller?.loadMissingServerHistory()
				}
			}
			failureBanner(
				controller: controller, history: history, storage: storage,
				message: message, isRetrying: isRetrying, serverFailed: serverFailed
			)
		}
	}

	@ViewBuilder
	private func failureBanner(
		controller: TranscriptController?,
		history: TranscriptHistoryRecovery?,
		storage: ScrollbackStorageRecovery,
		message: String?,
		isRetrying: Bool,
		serverFailed: Bool
	) -> some View {
		if message != nil || serverFailed || isRetrying {
			let retryLocal = message != nil
			let retryServer = serverFailed
			let localAction = TranscriptNoticeBanner.Action(
				title: String(localized: .Transcript.retry),
				identifier: AccessibilityIdentifier.historyRetry,
				isEnabled: isRetrying == false
			) {
				if let controller {
					controller.history.retry()
				} else {
					storage.isRetrying = true
					Task {
						_ = await scrollback.retryLoading()
						storage.isRetrying = false
					}
				}
			}
			let serverAction = TranscriptNoticeBanner.Action(
				title: String(localized: .Transcript.retryServer),
				identifier: AccessibilityIdentifier.serverHistoryRetry,
				isEnabled: history?.serverRetryIsAvailable == true
			) { controller?.history.server.retry() }
			let startNewAction = TranscriptNoticeBanner.Action(
				title: String(localized: .ChatHistory.startNewHistory),
				identifier: AccessibilityIdentifier.historyStartNew,
				isEnabled: isRetrying == false
			) {
				history?.isRetrying = true
				storage.isRetrying = true
				Task {
					let started = await (controller?.scrollback ?? scrollback).startNewHistory()
					history?.isRetrying = false
					storage.isRetrying = false
					if started {
						controller?.history.retry()
					}
				}
			}
			/* One action leads. The local store's retry comes first when it is
			 what failed; the server's retry leads only when it is all that did,
			 and stays reachable beside the local one when both have. A history
			 file that cannot be read takes that place: retrying alone will not
			 help it. */
			TranscriptNoticeBanner(
				symbol: "exclamationmark.triangle.fill",
				symbolTint: nil,
				symbolLabel: String(localized: .Transcript.warningAccessibility),
				title: serverFailed && message == nil ?
					String(localized: .Transcript.serverHistoryCouldNotBeLoaded) :
					String(localized: .Transcript.localHistoryNeedsAttention),
				detail: message ?? history?.serverFailureReason,
				isBusy: isRetrying,
				primaryAction: retryLocal ? localAction : (retryServer ? serverAction : nil),
				secondaryAction: storage.canStartNewHistory ? startNewAction : (retryLocal && retryServer ? serverAction : nil),
				identifier: AccessibilityIdentifier.historyRecovery
			)
		}
	}
}

/** The banner over a window of stored history: this is not the end of the
 conversation, and one control returns to it. New lines are stored while it is
 up, so nothing is missed. */
struct TranscriptDetachedBanner: View {
	let returnToLive: () -> Void

	var body: some View {
		TranscriptNoticeBanner(
			symbol: "clock.arrow.circlepath",
			title: String(localized: .Transcript.viewingHistory),
			primaryAction: .init(
				title: String(localized: .Transcript.returnToLive),
				identifier: AccessibilityIdentifier.historyReturnToLive,
				perform: returnToLive
			),
			identifier: AccessibilityIdentifier.historyWindowBanner
		)
	}
}

/** The banner over a conversation missing messages the server still has:
 a catch-up after a long absence stopped short of them. One action loads
 them, and becomes Try Again with the server's reason if loading failed. */
struct TranscriptMissingHistoryBanner: View {
	let state: MissingServerHistoryState
	let load: () -> Void

	var body: some View {
		let failure: String? = if case let .failed(reason) = state {
			reason
		} else {
			nil
		}
		let failed = if case .failed = state {
			true
		} else {
			false
		}
		TranscriptNoticeBanner(
			symbol: "exclamationmark.triangle.fill",
			symbolTint: nil,
			symbolLabel: String(localized: .Transcript.warningAccessibility),
			title: String(localized: .Transcript.missingHistoryTitle),
			detail: failed ? (failure.map { String(localized: .Transcript.missingHistoryFailed($0)) }
				?? String(localized: .Transcript.missingHistoryFailedWithoutReason)) : nil,
			isBusy: state == .loading,
			primaryAction: .init(
				title: String(localized: failed ? .Transcript.missingHistoryRetry : .Transcript.missingHistoryLoad),
				identifier: AccessibilityIdentifier.missingHistoryLoad,
				isEnabled: state != .loading,
				perform: load
			),
			identifier: AccessibilityIdentifier.missingHistoryBanner
		)
	}
}
