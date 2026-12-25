// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// The user's own profile on a server is not a secret, so it is stored and
/// carried by a settings transfer.
@MainActor
@Suite("Remembered server profile")
struct ServerProfilePreferenceTests {
	@Test("The profile survives persistence and settings transfer")
	func survivesPersistenceAndTransfer() throws {
		var config = ServerConfig(connectionName: "Example")
		config.serverProfile = ServerProfilePreference(displayName: "Ada Lovelace", avatar: nil, color: "#112233")

		let restored = try #require(PropertyListModel.decode(ServerConfig.self, from: config.dictionaryValue))
		#expect(restored.serverProfile == config.serverProfile)

		let transferred = try SettingsSessionArchive.decode(.array([
			.dictionary(SettingsSessionArchive.portableDictionary(config)),
		])).sessions
		#expect(transferred.first?.serverProfile == config.serverProfile)
	}

	@Test("An import skips and names an unknown profile field")
	func unknownFieldIsIgnored() throws {
		var config = ServerConfig(connectionName: "Example")
		config.serverProfile = ServerProfilePreference(displayName: "Ada")
		var dictionary = SettingsSessionArchive.portableDictionary(config)
		dictionary[ServerConfig.CodingKeys.serverProfile.rawValue] = .dictionary(["pronouns": .string("they")])

		let decoded = try SettingsSessionArchive.decode(.array([.dictionary(dictionary)]))
		#expect(decoded.ignoredFields == ["pronouns"])
		#expect(decoded.sessions.first?.serverProfile == ServerProfilePreference())
	}
}
