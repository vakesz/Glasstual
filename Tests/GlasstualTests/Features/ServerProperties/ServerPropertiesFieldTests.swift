// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
import Testing

@Suite("Server properties fields")
@MainActor
struct ServerPropertiesFieldTests {
	@Test(
		"Only SOCKS5 and HTTP proxies take an address",
		arguments: [
			(ConnectionProxyKind.none, false),
			(.automatic, false),
			(.socks5, true),
			(.HTTP, true),
			(.tor, false),
		]
	)
	func proxyTypesThatTakeAnAddress(type: ConnectionProxyKind, takesAddress: Bool) {
		#expect(ServerPropertiesModel.proxyTypeUsesAddress(type) == takesAddress)
	}

	@Test("An emptied optional field is stored as missing, not as empty text")
	func emptiedOptionalFieldsAreMissing() {
		var config = ServerConfig()
		config.awayNickname = "away"
		config.ctcpVersionReply = "version"
		config.proxyAddress = "proxy.example"
		config.proxyUsername = "proxy"
		var draft = ServerPropertiesDraft(config: config, networkList: NetworkList())
		draft.config.awayNickname = " "
		draft.config.ctcpVersionReply = ""
		draft.proxyAddress = ""
		draft.proxyUsername = " "

		let submitted = draft.submittedConfig(primaryServer: ServerEndpoint())

		#expect(submitted.awayNickname == nil)
		#expect(submitted.ctcpVersionReply == nil)
		#expect(submitted.proxyAddress == nil)
		#expect(submitted.proxyUsername == nil)
	}

	/// The switches of settings a configuration has always stored, which the
	/// editor has to carry through a save.
	@Test("Every switch the panes offer survives a save", arguments: [
		\ServerConfig.sendAuthenticationRequestsToUserServ,
		\ServerConfig.saslAuthenticationDisableExternalMechanism,
		\ServerConfig.sendWhoCommandRequestsToChannels,
		\ServerConfig.zncIgnoreUserNotifications,
	] as [WritableKeyPath<ServerConfig, Bool> & Sendable])
	func switchesRoundTrip(setting: WritableKeyPath<ServerConfig, Bool> & Sendable) throws {
		var config = ServerConfig(connectionName: "Libera")
		config.nickname = "someone"
		config.username = "someone"
		config.realName = "Someone"
		config.serverList = [ServerEndpoint(serverAddress: "irc.libera.chat", serverPort: 6697)]
		let model = ServerPropertiesModel(config: config)
		model.config[keyPath: setting].toggle()

		let submitted = try #require(model.submittedConfig())
		let restored = try #require(PropertyListModel.decode(ServerConfig.self, from: PropertyListModel.encode(submitted)))
		#expect(restored[keyPath: setting] != config[keyPath: setting])
	}

	/** A keyword typed in Regular Expression mode has to compile.

	 The renderer builds the expression with `try?`, so a pattern that does not
	 compile stopped highlighting and said nothing; the sheet only ever checked
	 that the field was not empty. */
	@Test("An unusable pattern is rejected only where patterns are what is matched")
	func regularExpressionKeywordsAreValidated() {
		#expect(HighlightKeywordPattern.isValid("^alice[0-9]+$"))
		#expect(HighlightKeywordPattern.isValid("alice(") == false)
		#expect(HighlightKeywordPattern.isValid("[unclosed") == false)

		#expect(
			HighlightKeywordPattern.validationError(for: "alice(", usesRegularExpression: true)
				== ApplicationStrings.invalidRegularExpression
		)
		#expect(HighlightKeywordPattern.validationError(for: "alice(", usesRegularExpression: false) == nil)
		#expect(HighlightKeywordPattern.validationError(for: "^alice$", usesRegularExpression: true) == nil)
	}

	/// A handle taken away from the main actor has to be on the container suite
	/// -- not on `UserDefaults.standard` -- and read back what the main actor
	/// wrote, which is what the sheet's own reads depend on.
	@Test("A detached defaults handle reads the container the main actor writes")
	func detachedHandleReadsTheContainerSuite() {
		let key = SettingsKey(
			"Tests -> Server Properties -> Flag",
			default: false,
			traits: [.unregistered, .uncatalogued]
		)
		defer { key.reset() }

		key.value = true

		let detached = GlasstualUserDefaults.suite()
		#expect(detached.suiteName == GlasstualUserDefaults.container.suiteName)
		#expect(detached[key])
	}
}
