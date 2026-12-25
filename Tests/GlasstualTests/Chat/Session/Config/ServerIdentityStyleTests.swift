// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
import Testing

@MainActor
@Suite("Server sidebar identity persistence")
struct ServerIdentityStyleTests {
	@Test("Server color and symbol survive persistence and settings transfer")
	func identitySurvivesPersistenceAndTransfer() throws {
		var config = ServerConfig(connectionName: "Swift")
		config.sidebarIdentity = ServerIdentityStyle(color: .purple, icon: .code)
		let restored = try #require(PropertyListModel.decode(ServerConfig.self, from: config.dictionaryValue))
		#expect(restored.sidebarIdentity == config.sidebarIdentity)
		let transferred = try SettingsSessionArchive.decode(.array([
			.dictionary(SettingsSessionArchive.portableDictionary(config)),
		])).sessions
		#expect(transferred.first?.sidebarIdentity == config.sidebarIdentity)
	}

	@Test("Malformed stored choices fall back independently, while imports reject them",
	      arguments: [ServerConfig.CodingKeys.sidebarColor, .sidebarIcon])
	func malformedChoices(_ key: ServerConfig.CodingKeys) throws {
		var config = ServerConfig(connectionName: "Swift")
		config.sidebarIdentity = ServerIdentityStyle(color: .teal, icon: .leaf)
		var dictionary = config.dictionaryValue
		dictionary[key.rawValue] = .string("unknown-choice")
		let restored = try #require(PropertyListModel.decode(ServerConfig.self, from: dictionary))
		#expect(restored.sidebarIdentity.color == (key == .sidebarColor ? .standard : .teal))
		#expect(restored.sidebarIdentity.icon == (key == .sidebarIcon ? .network : .leaf))
		#expect(throws: SettingsTransferError.self) {
			try SettingsSessionArchive.decode(.array([.dictionary(dictionary)]))
		}
	}

	@Test("Every offered symbol can be rendered by AppKit", arguments: ServerIdentityStyle.Icon.allCases)
	func symbolExists(_ icon: ServerIdentityStyle.Icon) {
		#expect(NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: nil) != nil)
	}
}
