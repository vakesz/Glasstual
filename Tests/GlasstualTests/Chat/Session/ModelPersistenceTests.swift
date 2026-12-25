// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
import Testing

@MainActor
@Suite("IRC model persistence")
struct ModelPersistenceTests {
	@Test("A seeded channel config takes the declared defaults")
	func channelConfigDefaults() throws {
		let defaults = ConversationConfig.seed(withName: "#general")

		#expect(defaults.autoJoin)
		#expect(defaults.pushNotifications)
		#expect(defaults.showsUnreadCount)
		#expect(defaults.type == .channel)
		#expect(defaults.name == "#general")
		#expect(defaults.uniqueIdentifier.isEmpty == false)

		let stored = try #require(PropertyListModel.decode(ConversationConfig.self, from: [
			"name": "#stored",
			"autoJoin": false,
			"ignoreGeneralEventMessages": true,
			"pushNotifications": false,
			"showsUnreadCount": false,
		]))

		#expect(stored.autoJoin == false)
		#expect(stored.ignoreGeneralEventMessages)
		#expect(stored.pushNotifications == false)
		#expect(stored.showsUnreadCount == false)
	}

	/// Duplicating a channel is how "Add channel" seeds itself from the selected
	/// one, so everything but the identity has to come across.
	@Test("A unique copy takes a new identifier and keeps the rest of the channel")
	func channelConfigUniqueCopyTakesANewIdentifier() {
		var config = ConversationConfig(name: "#swift")
		config.label = "Swift migration"
		config.defaultModes = "+nt"
		config.pendingSecretKey = PendingKeychainSecret("join-key")

		let unique = config.uniqueCopy(carrying: KeychainSecrets())

		#expect(unique.name == "#swift")
		#expect(unique.label == "Swift migration")
		#expect(unique.defaultModes == "+nt")
		#expect(unique.pendingSecretKey == .set("join-key"))
		#expect(unique.uniqueIdentifier != config.uniqueIdentifier)
		#expect(unique.uniqueIdentifier.isEmpty == false)
	}

	@Test("A unique copy of a highlight condition takes a new identifier")
	func highlightMatchConditionUniqueCopyTakesANewIdentifier() {
		let original = HighlightMatchCondition(matchKeyword: "ping")

		let unique = original.uniqueCopy()

		#expect(unique.matchKeyword == "ping")
		#expect(unique.matchIsExcluded == original.matchIsExcluded)
		#expect(unique.uniqueIdentifier != original.uniqueIdentifier)
		#expect(unique.uniqueIdentifier.isEmpty == false)
	}

	@Test("A unique copy of a server carries the password over under a new identifier")
	func serverPasswordAndUniqueCopy() {
		var server = ServerEndpoint(serverAddress: "chat.example.test", serverPort: 6667)
		server.pendingServerPassword = PendingKeychainSecret("s3cret")

		let unique = server.uniqueCopy(carrying: KeychainSecrets())

		#expect(unique.serverAddress == "chat.example.test")
		#expect(unique.uniqueIdentifier != server.uniqueIdentifier)
		#expect(unique.pendingServerPassword == .set("s3cret"))
	}
}
