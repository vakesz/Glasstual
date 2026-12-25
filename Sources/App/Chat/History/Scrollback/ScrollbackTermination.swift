// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The callers waiting on the save that application termination asked for.

 Termination asks once and may ask again before the save has finished, so the
 asks accumulate into one batch rather than starting a second save. The batch
 runs when a save succeeds — either the one termination started, or a later
 retry after the reader repaired the database — and a failed save leaves it
 waiting, which is what keeps the app alive long enough to try again. */
@MainActor
final class ScrollbackTermination {
	private var pendingCompletions: [@MainActor @Sendable () -> Void]?
	private var task: Task<Void, Never>?

	isolated deinit {
		task?.cancel()
	}

	/// Whether a save has been asked for and its callers have not run yet.
	var isPending: Bool {
		pendingCompletions != nil
	}

	/// Adds `completionBlock` to the batch and reports whether this is the ask
	/// that has to start the save; a later ask joins the one already running.
	func addCompletion(_ completionBlock: (@MainActor @Sendable () -> Void)?) -> Bool {
		guard var completions = pendingCompletions else {
			pendingCompletions = completionBlock.map { [$0] } ?? []
			return true
		}
		if let completionBlock {
			completions.append(completionBlock)
			pendingCompletions = completions
		}
		return false
	}

	/// Runs the save on the main actor, replacing any earlier one.
	func save(_ operation: @escaping @MainActor @Sendable () async -> Void) {
		task?.cancel()
		task = Task { @MainActor in
			await operation()
		}
	}

	/// Returns once the save in flight has finished, if there is one.
	func waitForSave() async {
		await task?.value
	}

	/// Lets the batch go, now that the database is closed.
	func complete() {
		guard let completions = pendingCompletions else { return }
		pendingCompletions = nil
		for completion in completions {
			completion()
		}
	}
}
