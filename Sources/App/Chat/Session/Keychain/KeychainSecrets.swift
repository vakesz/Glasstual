// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Security

/** What one read of several keychain items came to.

 An item in neither dictionary does not exist. One in ``failures`` may exist,
 but its secret is not known, so it is never treated as a missing one. */
nonisolated struct KeychainSecrets: Sendable, Equatable {
	var values: [KeychainItem: String] = [:]
	/// The items the keychain refused to read, and why.
	var failures: [KeychainItem: OSStatus] = [:]

	/// Why `item` could not be read, or `nil` when it was read or is missing.
	func readError(for item: KeychainItem) -> KeychainReadError? {
		failures[item].flatMap { KeychainReadError(KeychainSecrets(failures: [item: $0])) }
	}

	/// Takes in edits that were written to the keychain.
	mutating func apply(_ edits: KeychainPersistence.Edits) {
		for (item, edit) in edits where edit != .unchanged {
			values[item] = edit.value(orStored: nil)
			failures[item] = nil
		}
	}
}

/** Reads keychain secrets away from the main actor.

 Every read is a synchronous `SecItemCopyMatching`. Connections and editors
 request their secrets together, off the main actor, and own the resulting
 snapshot for their session. */
nonisolated enum KeychainSecretLoader {
	typealias Read = @Sendable ([KeychainItem]) async -> KeychainSecrets

	/// Reads `items`. An item a cancelled task did not get to is a failure, so a
	/// partial read does not pass for an empty keychain.
	@concurrent
	static func read(_ items: [KeychainItem]) async -> KeychainSecrets {
		var secrets = KeychainSecrets()

		for item in Set(items) {
			if Task.isCancelled {
				secrets.failures[item] = errSecUserCanceled
				continue
			}
			switch item.passwordRead {
			case .absent: break
			case let .present(value): secrets.values[item] = value
			case let .unreadable(status): secrets.failures[item] = status
			}
		}

		return secrets
	}

	/** A duplicate of `config` that carries its secrets.

	 Throws ``KeychainReadError`` when a secret the duplicate needs could not be
	 read, because the duplicate would be saved without it. */
	static func duplicate(
		_ config: ServerConfig,
		load: Read = { await read($0) }
	) async throws -> ServerConfig {
		let secrets = await load(config.keychainItems)
		try Task.checkCancellation()
		if let error = KeychainReadError(secrets, applying: config.pendingKeychainEdits) {
			throw error
		}
		return config.uniqueCopy(carrying: secrets)
	}
}
