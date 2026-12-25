// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Which removal a line was indexed under.

 Opaque and compared only for equality. The directory hands out a new one each
 time a removal is requested, and never reuses one while a removal that holds
 it can still be waiting. */
nonisolated struct ScrollbackGeneration: Hashable, Sendable {
	private let rawValue: UInt32

	static let initial = ScrollbackGeneration(rawValue: 0)

	func advanced() -> Self {
		Self(rawValue: rawValue &+ 1)
	}
}

/** What one indexed line contributed, so the contribution can be withdrawn
 when the line goes.

 Laid out flat, with a flag for each optional part, so a contribution takes
 56 bytes rather than the padded optionals a literal spelling would. */
nonisolated struct ScrollbackContribution: Sendable {
	private struct Flags: OptionSet, Sendable {
		let rawValue: UInt8

		static let hasMessageIdentifier = Flags(rawValue: 1 << 0)
		static let hasFallbackKey = Flags(rawValue: 1 << 1)
		static let isConversation = Flags(rawValue: 1 << 2)
		static let hasReadMarker = Flags(rawValue: 1 << 3)
	}

	private let identifierDigest: LineDigest
	private let fallbackDigest: LineDigest
	let receivedAt: Date
	private let markerInterval: TimeInterval
	private let flags: Flags

	init(
		messageIdentifier: LineDigest?,
		fallbackKey: LineDigest?,
		receivedAt: Date,
		isConversation: Bool,
		readMarkerTimestamp: Date?
	) {
		var flags: Flags = []
		if messageIdentifier != nil {
			flags.insert(.hasMessageIdentifier)
		}
		if fallbackKey != nil {
			flags.insert(.hasFallbackKey)
		}
		if isConversation {
			flags.insert(.isConversation)
		}
		if readMarkerTimestamp != nil {
			flags.insert(.hasReadMarker)
		}
		identifierDigest = messageIdentifier ?? .placeholder
		fallbackDigest = fallbackKey ?? .placeholder
		self.receivedAt = receivedAt
		markerInterval = readMarkerTimestamp?.timeIntervalSinceReferenceDate ?? 0
		self.flags = flags
	}

	var messageIdentifier: LineDigest? {
		flags.contains(.hasMessageIdentifier) ? identifierDigest : nil
	}

	var fallbackKey: LineDigest? {
		flags.contains(.hasFallbackKey) ? fallbackDigest : nil
	}

	var isConversation: Bool {
		flags.contains(.isConversation)
	}

	var readMarkerTimestamp: Date? {
		flags.contains(.hasReadMarker) ? Date(timeIntervalSinceReferenceDate: markerInterval) : nil
	}
}
