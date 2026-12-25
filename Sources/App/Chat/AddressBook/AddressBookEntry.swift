// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

enum AddressBookEntryKind: UInt, Sendable, Codable {
	case ignore = 0
	case userTracking = 1
	case mixed = 2
}

/** One address-book rule: a hostmask, what to suppress from whoever matches it,
 and whether to watch them come and go.

 A rule loaded from disk carries only the settings its `entryType` uses. The
 `.mixed` type is never stored: it only exists in the match cache, which is
 also where the hostmask is compiled. */
nonisolated struct AddressBookEntry: Codable, Equatable, Sendable {
	var uniqueIdentifier: String
	var entryType: AddressBookEntryKind
	var hostmask: String

	var ignoreClientToClientProtocol = false
	var ignoreFileTransferRequests = false
	var ignoreGeneralEventMessages = false
	var ignoreInlineMedia = false
	var ignoreNoticeMessages = false
	var ignorePrivateMessageHighlights = false
	var ignorePrivateMessages = false
	var ignorePublicMessageHighlights = false
	var ignorePublicMessages = false
	var muteMessages = false
	var trackUserActivity = false

	/** The rules a `.mixed` entry was merged from. Never persisted: a merged
	 entry only exists in the match cache. */
	var parentEntries: [AddressBookEntry]?

	init(
		uniqueIdentifier: String = UUID().uuidString,
		entryType: AddressBookEntryKind = .ignore,
		hostmask: String = ""
	) {
		self.uniqueIdentifier = uniqueIdentifier
		self.entryType = entryType
		self.hostmask = hostmask
	}

	enum CodingKeys: String, CodingKey {
		case uniqueIdentifier
		case entryType
		case hostmask
		case ignoreClientToClientProtocol
		case ignoreFileTransferRequests
		case ignoreGeneralEventMessages
		case ignoreInlineMedia
		case ignoreNoticeMessages
		case ignorePrivateMessageHighlights
		case ignorePrivateMessages
		case ignorePublicMessageHighlights
		case ignorePublicMessages
		case muteMessages
		case trackUserActivity
	}

	typealias FlagPath = Sendable & WritableKeyPath<AddressBookEntry, Bool>

	/// What a flag of a rule does to the person it matches.
	enum FlagPurpose: Sendable {
		/// Discards something the person sent or did.
		case ignoring
		/// Keeps the messages and silences their alerts.
		case muting
		/// Reports the person coming and going.
		case tracking
	}

	/// One stored on-or-off setting of a rule.
	struct Flag: Sendable {
		let key: CodingKeys
		let path: FlagPath
		let purpose: FlagPurpose

		init(_ key: CodingKeys, _ path: FlagPath, _ purpose: FlagPurpose = .ignoring) {
			self.key = key
			self.path = path
			self.purpose = purpose
		}

		/// Whether a rule of `kind` stores this setting.
		func isStored(by kind: AddressBookEntryKind) -> Bool {
			switch kind {
			case .ignore: purpose != .tracking
			case .userTracking: purpose == .tracking
			case .mixed: true
			}
		}
	}

	/// Every flag of a rule: storage, merging and the ignore defaults read this
	/// table, so a new flag is declared above and listed here.
	static let flags: [Flag] = [
		Flag(.ignoreClientToClientProtocol, \.ignoreClientToClientProtocol),
		Flag(.ignoreFileTransferRequests, \.ignoreFileTransferRequests),
		Flag(.ignoreGeneralEventMessages, \.ignoreGeneralEventMessages),
		Flag(.ignoreInlineMedia, \.ignoreInlineMedia),
		Flag(.ignoreNoticeMessages, \.ignoreNoticeMessages),
		Flag(.ignorePrivateMessageHighlights, \.ignorePrivateMessageHighlights),
		Flag(.ignorePrivateMessages, \.ignorePrivateMessages),
		Flag(.ignorePublicMessageHighlights, \.ignorePublicMessageHighlights),
		Flag(.ignorePublicMessages, \.ignorePublicMessages),
		Flag(.muteMessages, \.muteMessages, .muting),
		Flag(.trackUserActivity, \.trackUserActivity, .tracking),
	]

	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		let identifier = container.decode(String.self, forKey: .uniqueIdentifier, default: "")
		uniqueIdentifier = identifier.isEmpty ? UUID().uuidString : identifier
		hostmask = container.decode(String.self, forKey: .hostmask, default: "")
		entryType = AddressBookEntryKind(rawValue: container.decode(UInt.self, forKey: .entryType, default: 0)) ?? .ignore

		for flag in Self.flags where flag.isStored(by: entryType) {
			self[keyPath: flag.path] = container.decode(Bool.self, forKey: flag.key, default: false)
		}
	}

	/// Writes only the settings that differ from their default, so a stored
	/// entry re-encodes to exactly the dictionary it was read from.
	func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)

		if hostmask.isEmpty == false {
			try container.encode(hostmask, forKey: .hostmask)
		}

		if uniqueIdentifier.isEmpty == false {
			try container.encode(uniqueIdentifier, forKey: .uniqueIdentifier)
		}

		if entryType != .ignore {
			try container.encode(entryType.rawValue, forKey: .entryType)
		}

		for flag in Self.flags where flag.isStored(by: entryType) && self[keyPath: flag.path] {
			try container.encode(true, forKey: flag.key)
		}
	}
}

nonisolated extension AddressBookEntry {
	/// Muting keeps messages in history. These flags instead discard events.
	var ignoresEvents: Bool {
		Self.flags.contains { $0.purpose == .ignoring && self[keyPath: $0.path] }
	}

	/// An entry that suppresses everything from `hostmask`.
	static func newIgnoreEntry(forHostmask hostmask: String? = nil) -> AddressBookEntry {
		var entry = AddressBookEntry(entryType: .ignore, hostmask: hostmask ?? "")
		entry.ignoreEverything()

		return entry
	}

	/// Turns on every flag that discards something.
	mutating func ignoreEverything() {
		for flag in Self.flags where flag.purpose == .ignoring {
			self[keyPath: flag.path] = true
		}
	}

	/// An entry that only watches whoever matches it come and go.
	static func newUserTrackingEntry() -> AddressBookEntry {
		var entry = AddressBookEntry(entryType: .userTracking)
		entry.trackUserActivity = true

		return entry
	}

	/// The person a tracking rule names, or `nil` for any other rule.
	var trackingNickname: String? {
		entryType == .userTracking ? AddressBookEntryMatcher.nickname(from: hostmask) : nil
	}

	/// A copy under a fresh identity.
	func uniqueCopy() -> AddressBookEntry {
		var copy = self
		copy.uniqueIdentifier = UUID().uuidString

		return copy
	}
}
