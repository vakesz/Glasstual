// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Security

/// Answers keychain reads in place of the user's keychain.
nonisolated enum KeychainReadStub {
	/// A keychain that holds nothing.
	static let empty: KeychainSecretLoader.Read = { _ in KeychainSecrets() }

	/// A keychain that refuses every read, as a locked one does.
	static let refusing: KeychainSecretLoader.Read = { items in
		KeychainSecrets(failures: Dictionary(
			items.map { ($0, errSecInteractionNotAllowed) },
			uniquingKeysWith: { _, newest in newest }
		))
	}

	/// A keychain that holds `values`, of which a read returns what it asked for.
	static func holding(_ values: [KeychainItem: String]) -> KeychainSecretLoader.Read {
		{ items in KeychainSecrets(values: values.filter { items.contains($0.key) }) }
	}
}
