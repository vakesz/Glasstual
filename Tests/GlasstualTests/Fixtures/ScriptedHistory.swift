// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Synchronization

extension TranscriptHistorySource {
	/// History read as soon as the view loads, whatever the reader's setting,
	/// and empty unless the test answers otherwise.
	static func eager(
		reloadsScrollbackOnLaunch: Bool? = nil,
		fetchPage: @escaping PageFetcher = { _ in .page([]) }
	) -> Self {
		Self(
			loadsLazily: { false },
			reloadsScrollbackOnLaunch: {
				reloadsScrollbackOnLaunch ?? SettingsKeys.Logging.reloadScrollbackOnLaunch.value
			},
			fetchPage: fetchPage
		)
	}
}

/// Stored history whose answer a test changes between reads.
final class ScriptedHistory: Sendable {
	private let answer: Mutex<TranscriptHistorySource.PageFetcher>

	init(_ answer: @escaping TranscriptHistorySource.PageFetcher = { _ in .page([]) }) {
		self.answer = Mutex(answer)
	}

	/// Answers every read from now on.
	func respond(_ next: @escaping TranscriptHistorySource.PageFetcher) {
		answer.withLock { $0 = next }
	}

	func fetch(_ request: ScrollbackFetchRequest) async -> ScrollbackFetchOutcome {
		let answer = answer.withLock(\.self)
		return await answer(request)
	}
}
