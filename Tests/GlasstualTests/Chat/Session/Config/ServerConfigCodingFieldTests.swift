// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// The stored spelling of every setting, written out by hand: the session list
/// on disk and every exported configuration depend on it.
@MainActor
@Suite("Server configuration fields")
struct ServerConfigCodingFieldTests {
	private static let identity: [String: PropertyListValue] = [
		"dictionaryVersion": 1,
		"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-00000000000A",
		"connectionName": "Libera Chat",
		"sidebarColor": "teal",
		"sidebarIcon": "globe",
		"nickname": "swift-user",
		"awayNickname": "swift-user|away",
		"username": "swiftuser",
		"realName": "Swift User",
		"alternateNicknames": ["swift-user_"],
		"usesSASL": false,
		"saslMechanismPreference": "SCRAM-SHA-256",
		"saslUsesOnlyPreferredMechanism": true,
		"saslReauthenticatesAutomatically": false,
		"saslAuthenticationDisableExternalMechanism": true,
		"sendAuthenticationRequestsToUserServ": true,
		"identityClientSideCertificate": .data(Data([1, 2, 3])),
	]

	private static let connection: [String: PropertyListValue] = [
		"addressType": 1,
		"connectionPrefersIPv4": true,
		"proxyType": 5,
		"proxyAddress": "proxy.example.test",
		"proxyPort": 9050,
		"proxyUsername": "proxy-user",
		"cipherSuites": 2,
		"validateServerCertificateChain": false,
		"primaryEncoding": 5,
		"fallbackEncoding": 12,
		"autoConnect": true,
		"autoReconnect": true,
		"autoSleepModeDisconnect": false,
		"performDisconnectOnReachabilityChange": false,
		"performPongTimer": false,
		"performDisconnectOnPongTimer": true,
		"disconnectOnSASLFailure": true,
	]

	private static let behaviour: [String: PropertyListValue] = [
		"autojoinWaitsForNickServ": true,
		"autojoinWaitsForConnectCommands": true,
		"autojoinDelayAfterConnectCommands": 12.0,
		"hideAutojoinDelayedWarnings": true,
		"hideNetworkUnavailabilityNotices": true,
		"sendWhoCommandRequestsToChannels": false,
		"setInvisibleModeOnConnect": true,
		"runConnectCommandsSilently": false,
		"sidebarItemExpanded": false,
		"zncIgnoreConfiguredAutojoin": true,
		"zncIgnorePlaybackNotifications": false,
		"zncIgnoreUserNotifications": true,
		"zncOnlyPlaybackLatest": false,
		"bouncerDiscoversNetworks": false,
		"bouncerHidesParent": true,
		"bouncerNetwork": ["parentIdentifier": "parent", "networkIdentifier": "7", "isRemoved": true],
		"normalLeavingComment": "Goodbye",
		"sleepModeLeavingComment": "Sleeping",
		"ctcpVersionReply": "Something else",
		"loginCommands": ["/msg NickServ identify"],
		"floodControlDelayTimerInterval": 5,
		"floodControlMaximumMessages": 9,
		"lastMessageServerTime": 1000.5,
		"serverProfile": ["displayName": "Ada", "color": "#112233"],
	]

	private static let server: [String: PropertyListValue] = [
		"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-00000000000B",
		"serverAddress": "irc.libera.chat",
		"serverPort": 6697,
		"prefersSecuredConnection": true,
	]
	private static let conversation: [String: PropertyListValue] = [
		"name": "#swift",
		"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-00000000000C",
	]
	private static let highlight: [String: PropertyListValue] = [
		"matchKeyword": "release",
		"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-00000000000D",
		"matchIsExcluded": false,
	]
	private static let ignore: [String: PropertyListValue] = [
		"hostmask": "spammer!*@example.test",
		"uniqueIdentifier": "8B2F4C1A-0000-4000-8000-00000000000E",
		"ignorePublicMessages": true,
	]

	/// Every setting away from its default, as it is stored.
	private static var stored: [String: PropertyListValue] {
		var stored = identity
		stored.merge(connection) { first, _ in first }
		stored.merge(behaviour) { first, _ in first }
		stored["serverList"] = [.dictionary(server)]
		stored["conversationList"] = [.dictionary(conversation)]
		stored["highlightList"] = [.dictionary(highlight)]
		stored["ignoreList"] = [.dictionary(ignore)]
		return stored
	}

	/// The same settings as ``stored``, set through the properties.
	private static func configuration() throws -> ServerConfig {
		var config = ServerConfig(connectionName: "Libera Chat")
		setIdentity(of: &config)
		setConnection(of: &config)
		setBehaviour(of: &config)
		config.serverList = try [#require(PropertyListModel.decode(ServerEndpoint.self, from: server))]
		config.conversationList = try [#require(PropertyListModel.decode(ConversationConfig.self, from: conversation))]
		config.highlightList = try [#require(PropertyListModel.decode(HighlightMatchCondition.self, from: highlight))]
		config.ignoreList = try [#require(PropertyListModel.decode(AddressBookEntry.self, from: ignore))]
		return config
	}

	private static func setIdentity(of config: inout ServerConfig) {
		config.uniqueIdentifier = "8B2F4C1A-0000-4000-8000-00000000000A"
		config.sidebarIdentity = ServerIdentityStyle(color: .teal, icon: .globe)
		config.nickname = "swift-user"
		config.awayNickname = "swift-user|away"
		config.username = "swiftuser"
		config.realName = "Swift User"
		config.alternateNicknames = ["swift-user_"]
		config.usesSASL = false
		config.saslMechanismPreference = .scramSHA256
		config.saslUsesOnlyPreferredMechanism = true
		config.saslReauthenticatesAutomatically = false
		config.saslAuthenticationDisableExternalMechanism = true
		config.sendAuthenticationRequestsToUserServ = true
		config.identityClientSideCertificate = Data([1, 2, 3])
	}

	private static func setConnection(of config: inout ServerConfig) {
		config.addressType = .v4
		config.connectionPrefersIPv4 = true
		config.proxyType = .socks5
		config.proxyAddress = "proxy.example.test"
		config.proxyPort = 9050
		config.proxyUsername = "proxy-user"
		config.cipherSuites = .intermediate
		config.validateServerCertificateChain = false
		config.primaryEncoding = String.Encoding.isoLatin1.rawValue
		config.fallbackEncoding = String.Encoding.windowsCP1252.rawValue
		config.autoConnect = true
		config.autoReconnect = true
		config.autoSleepModeDisconnect = false
		config.performDisconnectOnReachabilityChange = false
		config.performPongTimer = false
		config.performDisconnectOnPongTimer = true
		config.disconnectOnSASLFailure = true
	}

	private static func setBehaviour(of config: inout ServerConfig) {
		config.autojoinWaitsForNickServ = true
		config.autojoinWaitsForConnectCommands = true
		config.autojoinDelayAfterConnectCommands = 12
		config.hideAutojoinDelayedWarnings = true
		config.hideNetworkUnavailabilityNotices = true
		config.sendWhoCommandRequestsToChannels = false
		config.setInvisibleModeOnConnect = true
		config.runConnectCommandsSilently = false
		config.sidebarItemExpanded = false
		config.zncIgnoreConfiguredAutojoin = true
		config.zncIgnorePlaybackNotifications = false
		config.zncIgnoreUserNotifications = true
		config.zncOnlyPlaybackLatest = false
		config.bouncerDiscoversNetworks = false
		config.bouncerHidesParent = true
		config.bouncerNetwork = BouncerNetworkBinding(
			parentIdentifier: "parent", networkIdentifier: "7", isRemoved: true
		)
		config.normalLeavingComment = "Goodbye"
		config.sleepModeLeavingComment = "Sleeping"
		config.ctcpVersionReply = "Something else"
		config.loginCommands = ["/msg NickServ identify"]
		config.floodControlDelayTimerInterval = 5
		config.floodControlMaximumMessages = 9
		config.lastMessageServerTime = 1000.5
		config.serverProfile = ServerProfilePreference(displayName: "Ada", color: "#112233")
	}

	@Test("The table covers every key but the version, once each")
	func tableCoversEveryKey() {
		let keys = ServerConfigCodingField.all.map(\.key)

		#expect(Set(keys).count == keys.count)
		#expect(Set(keys) == Set(ServerConfig.CodingKeys.allCases).subtracting([.dictionaryVersion]))
	}

	@Test("Every setting is stored under its key and read back")
	func everySettingRoundTrips() throws {
		let config = try Self.configuration()
		let encoded = PropertyListModel.encode(config)

		for (key, value) in Self.stored {
			#expect(encoded[key] == value, "\(key)")
		}
		#expect(Set(encoded.keys) == Set(Self.stored.keys))
		#expect(PropertyListModel.decode(ServerConfig.self, from: Self.stored) == config)
	}

	@Test("A value of the wrong type costs only its own setting")
	func wrongTypesFallBackToTheDefault() throws {
		let wrong = PropertyListValue.dictionary(["unexpected": "value"])
		var defaults = ServerConfig()
		let stored = Self.stored.mapValues { _ in wrong }

		let decoded = try #require(PropertyListModel.decode(ServerConfig.self, from: stored))
		defaults.uniqueIdentifier = decoded.uniqueIdentifier
		/* A profile has only optional fields, so any dictionary reads as an
		 empty one. */
		defaults.serverProfile = ServerProfilePreference()

		#expect(decoded == defaults)
	}

	@Test("A number naming no known choice reads as the default choice")
	func unknownChoicesFallBackToTheDefault() throws {
		let decoded = try #require(PropertyListModel.decode(ServerConfig.self, from: [
			"addressType": 99, "proxyType": 99, "cipherSuites": 99, "saslMechanismPreference": "UNKNOWN",
			"primaryEncoding": .integer(Int(String.Encoding.utf16.rawValue)),
			"fallbackEncoding": .integer(Int(String.Encoding.utf16.rawValue)),
		]))

		#expect(decoded.addressType == .default)
		#expect(decoded.proxyType == .automatic)
		#expect(decoded.cipherSuites == .system)
		#expect(decoded.saslMechanismPreference == nil)
		#expect(decoded.primaryEncoding == String.Encoding.utf8.rawValue)
		#expect(decoded.fallbackEncoding == String.Encoding.isoLatin1.rawValue)
	}
}
