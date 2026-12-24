// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation

/// Identifiers that follow from a name instead of being random, so the same
/// thing found twice is filed under the same key.
nonisolated enum DerivedIdentifier {
	/// A version 5 style UUID over `name`. Conversations, logs and keychain items
	/// are stored under the result, so neither this nor a caller's name may change.
	static func uuidString(from name: String) -> String {
		var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
		bytes[6] = (bytes[6] & 0x0F) | 0x50
		bytes[8] = (bytes[8] & 0x3F) | 0x80

		return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }.uuidString
	}
}
