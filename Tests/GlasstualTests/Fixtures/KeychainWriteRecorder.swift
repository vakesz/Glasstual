// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
@testable import Glasstual

/// Records what a session would have written to the keychain, so no test
/// touches the user's.
@MainActor
final class KeychainWriteRecorder {
	private(set) var batches: [KeychainPersistence.Edits] = []

	private(set) lazy var persistence = KeychainPersistence(write: { [weak self] edits in
		await self?.record(edits)
	})

	/// Everything written so far, once every accepted write has finished.
	func finishedBatches() async -> [KeychainPersistence.Edits] {
		await persistence.finishForTermination { _ in false }
		return batches
	}

	private func record(_ edits: KeychainPersistence.Edits) {
		batches.append(edits)
	}
}
