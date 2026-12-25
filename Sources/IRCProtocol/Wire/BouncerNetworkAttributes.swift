// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The attribute grammar and the limits that keep a hostile bouncer bounded. */
public nonisolated enum BouncerNetworkAttributes {
	/// Networks one bouncer connection may define. Later ones are dropped.
	public static let maximumNetworks = 64
	static let maximumNetworkIdentifierLength = 64
	static let maximumAttributes = 32
	static let maximumKeyBytes = 64
	static let maximumValueBytes = 512

	/// A network identifier is a short token. `*` is excluded because it is the
	/// marker a deletion is announced with.
	public static func isValidNetworkIdentifier(_ identifier: String) -> Bool {
		guard identifier.isEmpty == false, identifier.utf8.count <= maximumNetworkIdentifierLength else {
			return false
		}
		return identifier.unicodeScalars.allSatisfy { scalar in
			scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar))
		}
	}

	/// The decoded attributes of one list, or `nil` when it exceeds a limit.
	public static func parse(_ text: String) -> [String: String]? {
		guard text.utf8.count <= MessageTagParser.maximumSectionContentLength else { return nil }
		let section = MessageTagParser.parsedTags(fromSection: text).tags
		guard section.count <= maximumAttributes else { return nil }
		for (key, value) in section where key.utf8.count > maximumKeyBytes || value.utf8.count > maximumValueBytes {
			return nil
		}
		return section
	}

	/// An attribute list as it travels: `key=value` pairs joined by `;`, with
	/// the message-tag escapes, so it is a single wire parameter.
	static func serialize(_ pairs: [(String, String)]) -> String {
		pairs.map { "\($0.0)=\(MessageTagValue.escaped($0.1))" }.joined(separator: ";")
	}
}
