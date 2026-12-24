// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// Where a transcript stands in its history, and what each step resets.
@MainActor
@Suite("Transcript history recovery state")
struct TranscriptHistoryRecoveryTests {
	@Test("Showing a window counts as loaded, so no first load runs on top of it")
	func windowCountsAsLoaded() {
		let recovery = TranscriptHistoryRecovery()

		recovery.showWindow()

		#expect(recovery.position == .window)
		#expect(recovery.isDetachedFromLive)
		#expect(recovery.isLoaded)
		#expect(recovery.hasEverLoaded)
	}

	@Test("Returning to the live end leaves the newest page to be read again, as a later load")
	func returningUnloads() {
		let recovery = TranscriptHistoryRecovery()
		recovery.showWindow()

		recovery.returnToLive()

		#expect(recovery.position == .live)
		#expect(recovery.isLoaded == false)
		#expect(recovery.hasEverLoaded)
	}

	@Test("A reset leaves nothing loaded, in flight or reported")
	func resetStartsOver() {
		let recovery = TranscriptHistoryRecovery()
		recovery.showWindow()
		recovery.beginReload()
		recovery.beginOlderPage()
		recovery.initialFailure = .unavailable
		recovery.olderFailure = .invalidEntry
		recovery.serverFailed = true
		recovery.serverFailureReason = "No such target"
		recovery.missingServerHistory = .missing
		recovery.unavailableMessageNotice = true

		recovery.reset()

		#expect(recovery.position == .live)
		#expect(recovery.isLoaded == false)
		#expect(recovery.isReloading == false)
		#expect(recovery.isLoadingOlderPage == false)
		#expect(recovery.localMessage == nil)
		#expect(recovery.serverFailed == false)
		#expect(recovery.serverFailureReason == nil)
		#expect(recovery.missingServerHistory == .none)
		#expect(recovery.unavailableMessageNotice == false)
		#expect(recovery.hasEverLoaded)
	}

	@Test("A first load that failed is still a first load after a reset")
	func resetKeepsWhetherHistoryEverLoaded() {
		let recovery = TranscriptHistoryRecovery()
		recovery.beginReload()
		recovery.finishReload(succeeded: false)

		recovery.reset()

		#expect(recovery.hasEverLoaded == false)
	}
}
