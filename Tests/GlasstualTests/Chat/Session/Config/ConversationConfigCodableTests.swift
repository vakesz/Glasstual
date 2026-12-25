// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// A channel writes only the settings that differ from the default, plus its
/// name, identifier and (for anything but a channel) its type — the shape
/// `ce_dictionaryByRemovingDefaults` produced.
@Suite("Channel configuration property-list round trip")
@MainActor
struct ConversationConfigCodableTests {
	nonisolated struct StoredCase: Sendable, CustomTestStringConvertible {
		let testDescription: String
		let fixture: [String: PropertyListValue]
		let isDecoded: @Sendable (ConversationConfig) -> Bool
	}

	nonisolated static let storedCases: [StoredCase] = [
		// Captured from the class-based `ConversationConfig.dictionaryValue`.
		StoredCase(
			testDescription: "channel",
			fixture: [
				"name": "#swift",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000006",
				"autoJoin": false,
				"ignoreHighlights": true,
				"defaultTopic": "Swift talk",
			],
			isDecoded: {
				$0.type == .channel && $0.autoJoin == false && $0.ignoreHighlights && $0.defaultTopic == "Swift talk"
			}
		),
		StoredCase(
			testDescription: "query",
			fixture: [
				"name": "alice",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000007",
				"type": 1,
			],
			isDecoded: { $0.type == .direct }
		),
		// The default modes are stored under the name of the property they set.
		StoredCase(
			testDescription: "default modes",
			fixture: [
				"name": "#swift",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000008",
				"defaultModes": "+nt",
			],
			isDecoded: { $0.defaultModes == "+nt" }
		),
		StoredCase(
			testDescription: "hidden-event flag",
			fixture: [
				"name": "#swift",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000009",
				"ignoreGeneralEventMessages": true,
			],
			isDecoded: { $0.generalEventMessageDisplay == .hide }
		),
		// Written before mutes had an end or levels existed.
		StoredCase(
			testDescription: "muted channel",
			fixture: [
				"name": "#swift",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000010",
				"pushNotifications": false,
			],
			isDecoded: {
				$0.notifications == ConversationNotifications(level: nil, mute: .untilTurnedOff)
					&& $0.effectiveNotificationLevel == .mentions
			}
		),
		StoredCase(
			testDescription: "level and timed mute of a direct conversation",
			fixture: [
				"name": "alice",
				"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-000000000011",
				"type": 1,
				"notificationLevel": "mentions",
				"mutedUntil": .date(Date(timeIntervalSince1970: 1_800_000_000)),
			],
			isDecoded: {
				$0.notifications == ConversationNotifications(
					level: .mentions, mute: .until(Date(timeIntervalSince1970: 1_800_000_000))
				)
			}
		),
	]

	@Test("A stored configuration re-encodes unchanged", arguments: storedCases)
	func roundTripsAStoredConfiguration(_ testCase: StoredCase) throws {
		let config = try #require(PropertyListModel.decode(ConversationConfig.self, from: testCase.fixture))

		#expect(testCase.isDecoded(config))
		#expect(PropertyListModel.encode(config) == testCase.fixture)
	}

	@Test("Muting a conversation survives the round trip")
	func muteSurvivesTheRoundTrip() throws {
		var config = ConversationConfig(name: "#swift")
		config.pushNotifications = false

		let restored = try #require(
			PropertyListModel.decode(ConversationConfig.self, from: PropertyListModel.encode(config))
		)

		#expect(restored.pushNotifications == false)
	}

	@Test("Every general-event display choice survives the round trip", arguments: GeneralEventMessageDisplay.allCases)
	func generalEventDisplayRoundTrips(_ display: GeneralEventMessageDisplay) throws {
		var config = ConversationConfig(name: "#swift")
		config.generalEventMessageDisplay = display

		let restored = try #require(
			PropertyListModel.decode(ConversationConfig.self, from: PropertyListModel.encode(config))
		)

		#expect(restored.generalEventMessageDisplay == display)
		#expect(restored.ignoreGeneralEventMessages == (display == .hide))
	}

	@Test("An explicit event display overrides the old hidden-event flag")
	func explicitEventDisplayWins() throws {
		let restored = try #require(PropertyListModel.decode(ConversationConfig.self, from: [
			"name": "#swift",
			"ignoreGeneralEventMessages": true,
			"generalEventMessageDisplay": "collapse",
		]))

		#expect(restored.generalEventMessageDisplay == .collapse)
		#expect(restored.ignoreGeneralEventMessages == false)
	}

	@Test("An unrecognized event display falls back to the old hidden-event setting")
	func unknownEventDisplayUsesLegacyFlag() throws {
		let restored = try #require(PropertyListModel.decode(ConversationConfig.self, from: [
			"name": "#swift",
			"ignoreGeneralEventMessages": true,
			"generalEventMessageDisplay": "future-mode",
		]))

		#expect(restored.generalEventMessageDisplay == .hide)
	}

	@Test("The channel key is not part of the encoded value")
	func secretKeyIsNeverEncoded() {
		var config = ConversationConfig(name: "#swift")
		config.pendingSecretKey = PendingKeychainSecret("hunter2")

		#expect(PropertyListModel.encode(config)["secretKey"] == nil)
		#expect(config.pendingSecretKey == .set("hunter2"))
	}

	/** `nil` used to mean "no edit" for the channel key, so there was no way to
	 say the key had been removed: flushing an emptied key left the keychain
	 item in place, and the next JOIN sent it again. */
	@Test("Clearing the channel key deletes the stored one when flushed")
	func clearedSecretKeyDeletesTheKeychainItem() async throws {
		var config = ConversationConfig(name: "#swift")
		#expect(config.keychainItem.write("stored-key"))
		defer { config.keychainItem.delete() }

		config.pendingSecretKey = PendingKeychainSecret("")

		#expect(config.pendingSecretKey == .cleared)
		#expect(config.uniqueCopy(carrying: KeychainSecrets()).pendingSecretKey == .cleared)

		let edits = config.pendingKeychainEdits
		try await KeychainWriter.shared.apply(edits)
		config.acknowledgeKeychainEdits(edits)

		#expect(config.pendingSecretKey == .unchanged)
		#expect(config.keychainItem.passwordRead == .absent)
	}

	@Test("An unknown level and an unreadable end read as if they were not stored")
	func unreadableNotificationsFallBack() throws {
		let restored = try #require(PropertyListModel.decode(ConversationConfig.self, from: [
			"name": "#swift", "notificationLevel": "whispers", "mutedUntil": "soon",
		]))

		#expect(restored.notifications == ConversationNotifications(level: nil, mute: .off))
	}

	@Test("A mute without an end wins over a leftover date")
	func muteWithoutAnEndWins() throws {
		let restored = try #require(PropertyListModel.decode(ConversationConfig.self, from: [
			"name": "#swift", "pushNotifications": false, "mutedUntil": .date(.now),
		]))

		#expect(restored.notifications.mute == .untilTurnedOff)
	}
}
