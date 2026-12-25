// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Security

/// Secrets that may be stored but could not be read, so what needed them stops
/// instead of going on without them.
nonisolated struct KeychainReadError: LocalizedError, Equatable {
	let items: Set<KeychainItem>
	/// Why the first of them could not be read.
	let status: OSStatus

	/// `nil` when nothing was refused, or only items `edits` supplies the secret
	/// of: an edit replaces whatever is stored.
	init?(_ secrets: KeychainSecrets, applying edits: KeychainPersistence.Edits = [:]) {
		let failures = secrets.failures.filter { edits[$0.key, default: .unchanged] == .unchanged }
		guard let first = failures.min(by: { $0.key.service < $1.key.service }) else { return nil }
		items = Set(failures.keys)
		status = first.value
	}

	var errorDescription: String? {
		SecCopyErrorMessageString(status, nil) as String? ?? String(status)
	}
}

extension KeychainReadError {
	/** Why `edits` must not be written: the keychain cannot say what one of them
	 would replace. `nil` when every item was read or does not exist.

	 Editors ask right before they write, because an edit may have been made
	 before the read that fills the fields answered. */
	static func blocking(
		_ edits: KeychainPersistence.Edits,
		read: KeychainSecretLoader.Read
	) async -> KeychainReadError? {
		guard edits.isEmpty == false else { return nil }
		return await KeychainReadError(read(Array(edits.keys)))
	}

	/// What to say when edited settings were not saved because of this.
	var saveFailureMessage: String {
		String(localized: .KeychainCredentials.keychainReadFailedSaveBody(localizedDescription))
	}

	/// Asks whether to read the keychain again. `body` says what did not happen.
	/// Return tries again and Escape gives up.
	func alert(body: String) -> AlertRequest {
		AlertRequest(
			title: String(localized: .KeychainCredentials.keychainReadFailedTitle),
			body: body,
			defaultButton: String(localized: .Prompts.keychainRetrySave),
			alternateButton: PromptStrings.Action.cancel,
			cancelButton: .alternate,
			keywords: [.default: .retry, .alternate: .cancel]
		)
	}
}
