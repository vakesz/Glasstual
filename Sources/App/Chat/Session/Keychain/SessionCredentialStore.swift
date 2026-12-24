// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** One session's secrets: read before a connection opens, held while it lasts,
 and written back when the user edits them.

 The session never asks the keychain for a secret while it is connecting or
 connected; it asks this store, whose answers were read off the main actor. */
final class SessionCredentialStore {
	/// Reads items from the keychain, off the main actor.
	var load: @Sendable ([KeychainItem]) async -> KeychainSecrets = { await KeychainSecretLoader.read($0) }

	/// Whether the notice saying a password was withheld from an unencrypted
	/// connection has been printed for this session.
	var reportedWithheldCredentials = false

	/// Set when the connection went to a host that is not one of the network's
	/// configured servers, such as a server-sent redirect. The account
	/// password is not sent to it.
	var withholdsAccountCredentials = false

	private let persistence: () -> KeychainPersistence
	private var passwords: [KeychainItem: String] = [:]
	private var resolvedItems: Set<KeychainItem> = []
	private var retiredItems: Set<KeychainItem> = []

	init(persistence: @escaping () -> KeychainPersistence) {
		self.persistence = persistence
	}

	// MARK: - The secrets in use

	func password(for item: KeychainItem) -> String? {
		passwords[item]
	}

	/// Whether the item's secret, or that it has none, is known.
	func hasResolved(_ item: KeychainItem) -> Bool {
		resolvedItems.contains(item)
	}

	/// Replaces what is held with what a read of `items` found, with `edits` laid
	/// over it. An item that could not be read stays unresolved.
	func install(_ stored: KeychainSecrets, items: [KeychainItem], applying edits: KeychainPersistence.Edits) {
		passwords = stored.values
		resolvedItems = Set(items).subtracting(stored.failures.keys)
		apply(edits)
	}

	func apply(_ edits: KeychainPersistence.Edits) {
		for (item, edit) in edits {
			if edit != .unchanged {
				resolvedItems.insert(item)
			}
			switch edit {
			case .unchanged: break
			case let .set(value): passwords[item] = value
			case .cleared: passwords[item] = nil
			}
		}
	}

	/// Drops the secrets and the decisions made about the connection they were
	/// read for. What is stored, and what is waiting to be deleted, stays.
	func forget() {
		passwords = [:]
		resolvedItems = []
		reportedWithheldCredentials = false
		withholdsAccountCredentials = false
	}

	// MARK: - Writing

	/// Writes `edits` to the keychain and calls `onCommit` once they are stored.
	func persist(
		_ edits: KeychainPersistence.Edits,
		onCommit: @escaping (KeychainPersistence.Edits) -> Void = { _ in }
	) {
		persistence().persist(edits, onSuccess: onCommit)
	}

	func delete(_ items: [KeychainItem]) {
		persist(Dictionary(
			items.map { ($0, PendingKeychainSecret.cleared) },
			uniquingKeysWith: { _, newest in newest }
		))
	}

	/// Marks an item for deletion once the connection using it has ended, so the
	/// live connection keeps its password until then.
	func retire(_ item: KeychainItem) {
		retiredItems.insert(item)
	}

	func deleteRetired() {
		delete(Array(retiredItems))
		retiredItems.removeAll()
	}
}
