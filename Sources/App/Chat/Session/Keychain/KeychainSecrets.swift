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
}

/** Reads keychain secrets away from the main actor.

 Every read is a synchronous `SecItemCopyMatching`. Connections and editors
 request their secrets together, off the main actor, and own the resulting
 snapshot for their session. */
nonisolated enum KeychainSecretLoader {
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

	/// The secrets of `items` an editor can show. One that could not be read is
	/// left out: an editor writes only the fields that were edited, so showing it
	/// as empty does not change it.
	static func passwords(for items: [KeychainItem]) async -> [KeychainItem: String] {
		await read(items).values
	}

	/** A duplicate of `config` that carries its secrets.

	 Throws ``KeychainReadError`` when a secret the duplicate needs could not be
	 read, because the duplicate would be saved without it. */
	static func duplicate(
		_ config: ServerConfig,
		load: @Sendable ([KeychainItem]) async -> KeychainSecrets = { await read($0) }
	) async throws -> ServerConfig {
		let secrets = await load(config.keychainItems)
		try Task.checkCancellation()
		if let error = KeychainReadError(secrets, applying: config.pendingKeychainEdits) {
			throw error
		}
		return config.uniqueCopy(carrying: secrets)
	}
}
