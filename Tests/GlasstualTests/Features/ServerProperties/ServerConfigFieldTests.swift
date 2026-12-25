// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What a `/serverconfig` setting accepts, and what an edit leaves alone.
@MainActor
@Suite("Server configuration command fields")
struct ServerConfigFieldTests {
	private func write(_ value: String, to name: String, of model: ServerPropertiesModel) throws -> Bool {
		try #require(ServerConfigField.named(name)).write(model, value)
	}

	@Test("Editing the highlights keeps two rules for one keyword apart")
	func highlightEditsKeepOtherRules() throws {
		var config = ServerConfig()
		let first = HighlightMatchCondition(matchKeyword: "foo", matchChannelId: "a", matchIsExcluded: false)
		let second = HighlightMatchCondition(matchKeyword: "foo", matchChannelId: "b", matchIsExcluded: false)
		config.highlightList = [first, second]
		let model = ServerPropertiesModel(config: config)

		#expect(try write("add -bar", to: "highlights", of: model))
		#expect(Array(model.config.highlightList.prefix(2)) == [first, second])
		#expect(model.config.highlightList.last?.matchKeyword == "bar")
		#expect(model.config.highlightList.last?.matchIsExcluded == true)

		#expect(try write("remove 1", to: "highlights", of: model))
		#expect(model.config.highlightList.first == second)
	}

	@Test("Editing the servers keeps the transport, path and identity of the others")
	func serverEditsKeepOtherEndpoints() throws {
		var config = ServerConfig()
		let plain = ServerEndpoint(serverAddress: "irc.example.test", serverPort: 443, prefersSecuredConnection: true)
		let webSocket = ServerEndpoint(
			serverAddress: "irc.example.test", serverPort: 443, prefersSecuredConnection: true,
			transport: .webSocket, webSocketPath: "/chat"
		)
		config.serverList = [plain, webSocket]
		let model = ServerPropertiesModel(config: config)

		#expect(try write("add other.example.test", to: "servers", of: model))
		#expect(Array(model.config.serverList.prefix(2)) == [plain, webSocket])
		let added = try #require(model.config.serverList.last)
		#expect(added.serverPort == ConnectionDefaults.serverPortSecure)
		#expect(added.prefersSecuredConnection)

		#expect(try write("remove 1", to: "servers", of: model))
		#expect(model.config.serverList.first == webSocket)
	}

	@Test("A server that cannot be read is refused and changes nothing", arguments: [
		"irc.example.test port", "irc.example.test 0", "irc.example.test 70000", "irc.example.test +", "not/an/address 6697",
		"irc.example.test 6697 extra",
	])
	func unreadableServerIsRefused(_ server: String) throws {
		let model = ServerPropertiesModel(config: ServerConfig())
		#expect(try write("add \(server)", to: "servers", of: model) == false)
		#expect(model.config.serverList.isEmpty)
	}

	@Test("A number is accepted at both ends of its range and refused one past them", arguments: [
		("flood-delay", 1, 60), ("flood-maximum", 1, 60), ("autojoin-delay", 0, 60),
	])
	func rangesMatchTheControls(name: String, lowest: Int, highest: Int) throws {
		let model = ServerPropertiesModel(config: ServerConfig())
		#expect(try write(String(lowest), to: name, of: model))
		#expect(try write(String(highest), to: name, of: model))
		#expect(try write(String(lowest - 1), to: name, of: model) == false)
		#expect(try write(String(highest + 1), to: name, of: model) == false)
	}

	@Test("Choosing the automatic mechanism stops insisting on one")
	func automaticMechanismClearsTheRestriction() throws {
		var config = ServerConfig()
		config.saslMechanismPreference = .plain
		config.saslUsesOnlyPreferredMechanism = true
		let model = ServerPropertiesModel(config: config)

		#expect(try write("automatic", to: "sasl-mechanism", of: model))
		#expect(model.config.saslMechanismPreference == nil)
		#expect(model.config.saslUsesOnlyPreferredMechanism == false)
	}

	@Test("An encoding that cannot carry IRC lines is refused", arguments: ["encoding", "fallback-encoding"])
	func wireIncompatibleEncodingIsRefused(_ name: String) throws {
		let model = ServerPropertiesModel(config: ServerConfig())
		#expect(try write("utf-16", to: name, of: model) == false)
		#expect(try write("no-such-encoding", to: name, of: model) == false)
		#expect(try write("utf-8", to: name, of: model))
	}
}
