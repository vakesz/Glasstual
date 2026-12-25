// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A point in a conversation's history a `CHATHISTORY` request counts from.
public nonisolated enum ChatHistoryReference: Equatable, Sendable {
	/// `msgid=<id>`
	case messageIdentifier(String)
	/// `timestamp=<ISO 8601 with milliseconds>`
	case timestamp(Date)
	/// `*`: no bound, which only `LATEST` accepts.
	case unbounded

	/// Whether `identifier` can go on the wire as a `msgid=` reference: not
	/// empty, not taken for a trailing parameter, and with nothing that would
	/// end the parameter or the line.
	public static func isValidMessageIdentifier(_ identifier: String) -> Bool {
		identifier.isEmpty == false && identifier.hasPrefix(":") == false
			&& identifier.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 || $0 == 32 }) == false
	}

	/// The reference of the type the server prefers, or of the other type when
	/// the server does not take the preferred one or there is no value for it;
	/// `nil` when neither is possible.
	public static func preferred(
		messageIdentifier: String?,
		timestamp: Date?,
		support: ChatHistoryReferenceSupport
	) -> ChatHistoryReference? {
		let byIdentifier = messageIdentifier
			.flatMap { support.messageIdentifiers && isValidMessageIdentifier($0) ? messageIdentifier : nil }
			.map(ChatHistoryReference.messageIdentifier)
		let byTimestamp = support.timestamps ? timestamp.map(ChatHistoryReference.timestamp) : nil

		return support.prefersTimestamps ? byTimestamp ?? byIdentifier : byIdentifier ?? byTimestamp
	}

	func wireValue(support: ChatHistoryReferenceSupport) throws(ChatHistoryCommandError) -> String {
		switch self {
		case let .messageIdentifier(identifier):
			guard support.messageIdentifiers else { throw .unsupportedReference }
			guard Self.isValidMessageIdentifier(identifier) else { throw .invalidMessageIdentifier }
			return "msgid=\(identifier)"
		case let .timestamp(date):
			guard support.timestamps else { throw .unsupportedReference }
			return "timestamp=\(ISO8601Timestamp.string(from: date))"
		case .unbounded:
			return "*"
		}
	}
}

/// Which reference types the server takes (`MSGREFTYPES`), and which it would
/// rather be sent. A server that does not say takes both, and is sent message
/// identifiers.
public nonisolated struct ChatHistoryReferenceSupport: Equatable, Sendable {
	public internal(set) var timestamps = true
	public var messageIdentifiers = true
	var prefersTimestamps = false

	public nonisolated init(timestamps: Bool = true, messageIdentifiers: Bool = true, prefersTimestamps: Bool = false) {
		self.timestamps = timestamps
		self.messageIdentifiers = messageIdentifiers
		self.prefersTimestamps = prefersTimestamps
	}
}
