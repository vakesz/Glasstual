// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Where a transcript's stored lines come from, and when they are read.

 The two decisions are closures because the settings behind them are read on
 each load, so a change takes effect at once, and because each setting is one
 value for the whole process while a test decides for one controller. */
struct TranscriptHistorySource {
	typealias PageFetcher = @Sendable @concurrent (ScrollbackFetchRequest) async -> ScrollbackFetchOutcome

	let fetchPage: PageFetcher
	/// Whether the first history read waits until the view becomes visible.
	let loadsLazily: @MainActor () -> Bool
	/// Whether a view's first load replays the stored scrollback, and whether
	/// closing the view keeps it.
	let reloadsScrollbackOnLaunch: @MainActor () -> Bool

	init(
		loadsLazily: @escaping @MainActor () -> Bool = { SettingsKeys.Logging.loadHistoryLazily.value },
		reloadsScrollbackOnLaunch: @escaping @MainActor () -> Bool = { SettingsKeys.Logging.reloadScrollbackOnLaunch.value },
		fetchPage: @escaping PageFetcher
	) {
		self.fetchPage = fetchPage
		self.loadsLazily = loadsLazily
		self.reloadsScrollbackOnLaunch = reloadsScrollbackOnLaunch
	}

	/// The history `scrollback` keeps, read as the reader's settings say.
	init(scrollback: Scrollback) {
		self.init { await scrollback.fetchOutcome($0) }
	}
}
