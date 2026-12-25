// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** A conversation as its connection stores it.

 A conversation that is not a channel keeps only its name, identifier and kind;
 the channel settings below are read and written only for `.channel`, so it
 carries nothing it cannot use. */
nonisolated struct ConversationConfig: Codable, Sendable, Equatable, Hashable {
	var uniqueIdentifier: String
	var name: String
	var type: ConversationKind

	var autoJoin = true
	var generalEventMessageDisplay: GeneralEventMessageDisplay = .show
	/// Whether events are hidden completely, the only case the inbound filter
	/// drops them in. This is also the stored form of `.hide`: a configuration
	/// that hides events writes this flag and not `generalEventMessageDisplay`.
	var ignoreGeneralEventMessages: Bool {
		get { generalEventMessageDisplay == .hide }
		set { generalEventMessageDisplay = newValue ? .hide : .show }
	}

	/// Whether a mention in this channel is worth interrupting for.
	var ignoreHighlights = false
	var inlineMediaDisabled = false
	var inlineMediaEnabled = false

	/// Whether images are shown here, given the app-wide setting: the
	/// conversation's own switch only ever inverts that default.
	func showsInlineMedia(settingsDefault: Bool) -> Bool {
		settingsDefault ? inlineMediaDisabled == false : inlineMediaEnabled
	}

	/// Whether this conversation notifies at all: `false` is a mute without an
	/// end. Read and written together with the two below through `notifications`.
	var pushNotifications = true
	/// When a timed mute ends.
	var mutedUntil: Date?
	/// What the person asked to hear about. `nil` follows the kind.
	var notificationLevel: NotificationLevel?
	var showsUnreadCount = true
	/// A pinned channel or direct conversation stays available across launches.
	var isFavorite = false

	var label: String?
	var defaultModes: String?
	var defaultTopic: String?

	/** An unflushed edit to the channel key: one waiting to be written to the
	 keychain, a request to delete the stored one, or a stored key read back so
	 a duplicate can carry it to its own identifier. Never encoded. */
	var pendingSecretKey: PendingKeychainSecret = .unchanged

	init(
		uniqueIdentifier: String = UUID().uuidString,
		name: String = "",
		type: ConversationKind = .channel
	) {
		self.uniqueIdentifier = uniqueIdentifier
		self.name = name
		self.type = type
	}

	/// The memberwise initialiser as a function value, so a list of names maps
	/// straight onto a list of configurations.
	static func seed(withName name: String) -> ConversationConfig {
		ConversationConfig(name: name)
	}

	/** How a conversation's configuration is spelled on disk.

	 Every key is the name of the property it sets. They are declared rather
	 than synthesized so that renaming a property is a deliberate act: the
	 stored session list and every exported configuration are keyed by these
	 strings. */
	enum CodingKeys: String, CodingKey {
		case uniqueIdentifier
		case name
		case type
		case autoJoin
		case ignoreGeneralEventMessages
		case generalEventMessageDisplay
		case ignoreHighlights
		case inlineMediaDisabled
		case inlineMediaEnabled
		case pushNotifications
		case mutedUntil
		case notificationLevel
		case showsUnreadCount
		case isFavorite
		case label
		case defaultModes
		case defaultTopic
	}

	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		let identifier = container.decode(String.self, forKey: .uniqueIdentifier, default: "")
		uniqueIdentifier = identifier.isEmpty ? UUID().uuidString : identifier
		name = container.decode(String.self, forKey: .name, default: Self.codingDefaults.name)
		type = container.decodeOptional(UInt.self, forKey: .type)
			.flatMap(ConversationKind.init(rawValue:)) ?? Self.codingDefaults.type
		decode(\.pushNotifications, forKey: .pushNotifications, from: container)
		mutedUntil = container.decodeOptional(Date.self, forKey: .mutedUntil)
		notificationLevel = container.decodeOptional(NotificationLevel.self, forKey: .notificationLevel)?.unlessStandard(for: type)
		decode(\.showsUnreadCount, forKey: .showsUnreadCount, from: container)
		decode(\.isFavorite, forKey: .isFavorite, from: container)

		guard type == .channel else {
			return
		}

		decodeChannelSettings(from: container)
	}

	/// What a key falls back to when it is absent, and what a value is left out
	/// for matching.
	private static let codingDefaults = ConversationConfig(uniqueIdentifier: "")

	private mutating func decode(
		_ path: WritableKeyPath<ConversationConfig, Bool>,
		forKey key: CodingKeys,
		from container: KeyedDecodingContainer<CodingKeys>
	) {
		self[keyPath: path] = container.decode(Bool.self, forKey: key, default: Self.codingDefaults[keyPath: path])
	}

	private func encode(
		_ path: KeyPath<ConversationConfig, Bool>,
		forKey key: CodingKeys,
		into container: inout KeyedEncodingContainer<CodingKeys>
	) throws {
		guard self[keyPath: path] != Self.codingDefaults[keyPath: path] else { return }
		try container.encode(self[keyPath: path], forKey: key)
	}

	private mutating func decodeChannelSettings(from container: KeyedDecodingContainer<CodingKeys>) {
		decode(\.autoJoin, forKey: .autoJoin, from: container)
		decode(\.ignoreGeneralEventMessages, forKey: .ignoreGeneralEventMessages, from: container)
		generalEventMessageDisplay = container.decode(
			GeneralEventMessageDisplay.self,
			forKey: .generalEventMessageDisplay,
			default: generalEventMessageDisplay
		)
		decode(\.ignoreHighlights, forKey: .ignoreHighlights, from: container)
		decode(\.inlineMediaDisabled, forKey: .inlineMediaDisabled, from: container)
		decode(\.inlineMediaEnabled, forKey: .inlineMediaEnabled, from: container)
		label = container.decodeOptional(String.self, forKey: .label)
		defaultModes = container.decodeOptional(String.self, forKey: .defaultModes)
		defaultTopic = container.decodeOptional(String.self, forKey: .defaultTopic)
	}

	/// Writes only the settings that differ from their default, so a stored
	/// channel re-encodes to exactly the dictionary it was read from.
	func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)

		try encode(\.pushNotifications, forKey: .pushNotifications, into: &container)
		try container.encodeIfPresent(mutedUntil, forKey: .mutedUntil)
		try container.encodeIfPresent(notificationLevel, forKey: .notificationLevel)
		try encode(\.isFavorite, forKey: .isFavorite, into: &container)
		try encode(\.showsUnreadCount, forKey: .showsUnreadCount, into: &container)

		if type == .channel {
			try encodeChannelSettings(into: &container)
		}

		try container.encode(name, forKey: .name)
		try container.encode(uniqueIdentifier, forKey: .uniqueIdentifier)

		if type != .channel {
			try container.encode(type.rawValue, forKey: .type)
		}
	}

	private func encodeChannelSettings(into container: inout KeyedEncodingContainer<CodingKeys>) throws {
		try container.encodeIfPresent(label, forKey: .label)
		try container.encodeIfPresent(defaultModes, forKey: .defaultModes)
		try container.encodeIfPresent(defaultTopic, forKey: .defaultTopic)
		try encode(\.autoJoin, forKey: .autoJoin, into: &container)
		/* Hiding is stored as `ignoreGeneralEventMessages`; only collapsing needs
		 the other key. */
		try encode(\.ignoreGeneralEventMessages, forKey: .ignoreGeneralEventMessages, into: &container)
		if generalEventMessageDisplay == .collapse {
			try container.encode(generalEventMessageDisplay, forKey: .generalEventMessageDisplay)
		}
		try encode(\.ignoreHighlights, forKey: .ignoreHighlights, into: &container)
		try encode(\.inlineMediaDisabled, forKey: .inlineMediaDisabled, into: &container)
		try encode(\.inlineMediaEnabled, forKey: .inlineMediaEnabled, into: &container)
	}
}

nonisolated extension ConversationConfig {
	var keychainItem: KeychainItem {
		.channelSecretKey(uniqueIdentifier)
	}

	/// A copy under a fresh identity, carrying the channel key `secrets` holds
	/// for this one so the duplicate does not lose it.
	func uniqueCopy(carrying secrets: KeychainSecrets) -> ConversationConfig {
		var copy = self
		copy.pendingSecretKey = pendingSecretKey.detached(from: secrets.values[keychainItem])
		copy.uniqueIdentifier = UUID().uuidString

		return copy
	}
}
