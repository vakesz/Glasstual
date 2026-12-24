// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** One stored setting of a connection: its key, how it is read and how it is
 written.

 Reading and writing sit side by side so the two cannot disagree about what an
 absent key means. A value the stored dictionary has in the wrong type costs
 that one setting, which takes its default. */
nonisolated struct ServerConfigCodingField: Sendable {
	typealias Key = ServerConfig.CodingKeys
	typealias Path<Value> = Sendable & WritableKeyPath<ServerConfig, Value>

	let key: Key
	let decode: @Sendable (inout ServerConfig, KeyedDecodingContainer<Key>) -> Void
	let encode: @Sendable (ServerConfig, inout KeyedEncodingContainer<Key>) throws -> Void
}

// MARK: - Kinds of field

private nonisolated extension ServerConfigCodingField {
	/// A setting left out of the dictionary while it sits on its default.
	static func setting<Value: Codable & Equatable & Sendable>(_ key: Key, _ path: Path<Value>) -> Self {
		Self(key: key, decode: { config, container in
			config[keyPath: path] = container.decode(
				Value.self, forKey: key, default: ServerConfig.codingDefaults[keyPath: path]
			)
		}, encode: { config, container in
			let value = config[keyPath: path]
			guard value != ServerConfig.codingDefaults[keyPath: path] else { return }
			try container.encode(value, forKey: key)
		})
	}

	/// A ``setting(_:_:)`` stored as its raw value. A raw value this build does
	/// not know takes the default.
	static func rawValue<Value: RawRepresentable & Sendable>(_ key: Key, _ path: Path<Value>) -> Self
		where Value.RawValue: Codable & Equatable & Sendable
	{
		Self(key: key, decode: { config, container in
			config[keyPath: path] = container.decodeOptional(Value.RawValue.self, forKey: key)
				.flatMap(Value.init(rawValue:)) ?? ServerConfig.codingDefaults[keyPath: path]
		}, encode: { config, container in
			let value = config[keyPath: path].rawValue
			guard value != ServerConfig.codingDefaults[keyPath: path].rawValue else { return }
			try container.encode(value, forKey: key)
		})
	}

	/// A value that is absent from the dictionary while it is `nil`.
	static func optional<Value: Codable & Sendable>(_ key: Key, _ path: Path<Value?>) -> Self {
		Self(key: key, decode: { config, container in
			config[keyPath: path] = container.decodeOptional(Value.self, forKey: key)
		}, encode: { config, container in
			try container.encodeIfPresent(config[keyPath: path], forKey: key)
		})
	}

	/// A value written whatever it is. An absent one keeps what a new
	/// configuration starts with, which for the identity is the user's settings.
	static func always<Value: Codable & Sendable>(_ key: Key, _ path: Path<Value>) -> Self {
		Self(key: key, decode: { config, container in
			config[keyPath: path] = container.decode(Value.self, forKey: key, default: config[keyPath: path])
		}, encode: { config, container in
			try container.encode(config[keyPath: path], forKey: key)
		})
	}

	/// A ``setting(_:_:)`` whose stored value `sanitized` corrects as it is read.
	static func setting<Value: Codable & Equatable & Sendable>(
		_ key: Key,
		_ path: Path<Value>,
		sanitized: @escaping @Sendable (Value) -> Value
	) -> Self {
		let plain = setting(key, path)
		return Self(key: key, decode: { config, container in
			plain.decode(&config, container)
			config[keyPath: path] = sanitized(config[keyPath: path])
		}, encode: plain.encode)
	}

	/// A text encoding. One the wire cannot carry, such as UTF-16, is read back
	/// as the default for its place, so the pane shows what is used.
	static func encoding(_ key: Key, _ path: Path<UInt>) -> Self {
		setting(key, path) { stored in
			TextEncodingOptions.wireCompatible(
				String.Encoding(rawValue: stored),
				otherwise: String.Encoding(rawValue: ServerConfig.codingDefaults[keyPath: path])
			).rawValue
		}
	}
}

// MARK: - The table

nonisolated extension ServerConfigCodingField {
	/// Every stored setting except the dictionary version, once each.
	static let all: [ServerConfigCodingField] = identity + connection + connectionPolicies + behaviour + bouncer + messages + lists

	/** The nickname, username and real name are always written: ``ServerConfig``
	 seeds them from the user's settings, so leaving one out would let a
	 configuration change the next time that setting did. */
	private static let identity: [ServerConfigCodingField] = [
		uniqueIdentifier,
		.setting(.connectionName, \.connectionName),
		.setting(.sidebarColor, \.sidebarIdentity.color),
		.setting(.sidebarIcon, \.sidebarIdentity.icon),
		.always(.nickname, \.nickname),
		awayNickname,
		.always(.username, \.username),
		.always(.realName, \.realName),
		.setting(.alternateNicknames, \.alternateNicknames),
		.setting(.usesSASL, \.usesSASL),
		saslMechanismPreference,
		.setting(.saslUsesOnlyPreferredMechanism, \.saslUsesOnlyPreferredMechanism),
		.setting(.saslReauthenticatesAutomatically, \.saslReauthenticatesAutomatically),
		.setting(.saslAuthenticationDisableExternalMechanism, \.saslAuthenticationDisableExternalMechanism),
		.setting(.sendAuthenticationRequestsToUserServ, \.sendAuthenticationRequestsToUserServ),
		.optional(.identityClientSideCertificate, \.identityClientSideCertificate),
	]

	private static let connection: [ServerConfigCodingField] = [
		.rawValue(.addressType, \.addressType),
		.setting(.connectionPrefersIPv4, \.connectionPrefersIPv4),
		.rawValue(.proxyType, \.proxyType),
		.optional(.proxyAddress, \.proxyAddress),
		.setting(.proxyPort, \.proxyPort),
		.optional(.proxyUsername, \.proxyUsername),
		.rawValue(.cipherSuites, \.cipherSuites),
		.setting(.validateServerCertificateChain, \.validateServerCertificateChain),
		.encoding(.primaryEncoding, \.primaryEncoding),
		.encoding(.fallbackEncoding, \.fallbackEncoding),
	]

	private static let connectionPolicies: [ServerConfigCodingField] = [
		.setting(.autoConnect, \.autoConnect),
		.setting(.autoReconnect, \.autoReconnect),
		.setting(.autoSleepModeDisconnect, \.autoSleepModeDisconnect),
		.setting(.performDisconnectOnReachabilityChange, \.performDisconnectOnReachabilityChange),
		.setting(.performPongTimer, \.performPongTimer),
		.setting(.performDisconnectOnPongTimer, \.performDisconnectOnPongTimer),
		.setting(.disconnectOnSASLFailure, \.disconnectOnSASLFailure),
	]

	private static let behaviour: [ServerConfigCodingField] = [
		.setting(.autojoinWaitsForNickServ, \.autojoinWaitsForNickServ),
		.setting(.autojoinWaitsForConnectCommands, \.autojoinWaitsForConnectCommands),
		.setting(.autojoinDelayAfterConnectCommands, \.autojoinDelayAfterConnectCommands) {
			ServerConfigDefaults.autojoinConnectCommandDelay(clamping: $0)
		},
		.setting(.hideAutojoinDelayedWarnings, \.hideAutojoinDelayedWarnings),
		.setting(.hideNetworkUnavailabilityNotices, \.hideNetworkUnavailabilityNotices),
		.setting(.sendWhoCommandRequestsToChannels, \.sendWhoCommandRequestsToChannels),
		.setting(.setInvisibleModeOnConnect, \.setInvisibleModeOnConnect),
		.setting(.runConnectCommandsSilently, \.runConnectCommandsSilently),
		.setting(.sidebarItemExpanded, \.sidebarItemExpanded),
	]

	private static let bouncer: [ServerConfigCodingField] = [
		.setting(.zncIgnoreConfiguredAutojoin, \.zncIgnoreConfiguredAutojoin),
		.setting(.zncIgnorePlaybackNotifications, \.zncIgnorePlaybackNotifications),
		.setting(.zncIgnoreUserNotifications, \.zncIgnoreUserNotifications),
		.setting(.zncOnlyPlaybackLatest, \.zncOnlyPlaybackLatest),
		.setting(.bouncerDiscoversNetworks, \.bouncerDiscoversNetworks),
		.setting(.bouncerHidesParent, \.bouncerHidesParent),
		.optional(.bouncerNetwork, \.bouncerNetwork),
	]

	private static let messages: [ServerConfigCodingField] = [
		.setting(.normalLeavingComment, \.normalLeavingComment),
		.setting(.sleepModeLeavingComment, \.sleepModeLeavingComment),
		.optional(.ctcpVersionReply, \.ctcpVersionReply),
		/* Written even when empty: a configuration export withholds the connect
			commands by removing the key, so an absent list and an empty list mean
			different things to an import. */
		.always(.loginCommands, \.loginCommands),
		.setting(.floodControlDelayTimerInterval, \.floodControlDelayTimerInterval),
		.setting(.floodControlMaximumMessages, \.floodControlMaximumMessages),
		.setting(.lastMessageServerTime, \.lastMessageServerTime),
		.optional(.serverProfile, \.serverProfile),
	]

	private static let lists: [ServerConfigCodingField] = [
		.setting(.serverList, \.serverList),
		.setting(.conversationList, \.conversationList),
		// A persisted condition missing its keyword can never match; skip it
		// rather than carrying a half-built entry through the app.
		.setting(.highlightList, \.highlightList) { $0.filter(\.isWellFormed) },
		.setting(.ignoreList, \.ignoreList),
	]
}

// MARK: - Fields with a rule of their own

private nonisolated extension ServerConfigCodingField {
	/// Every configuration has an identifier: a missing or empty one leaves the
	/// new one the configuration was made with.
	static let uniqueIdentifier = Self(key: .uniqueIdentifier, decode: { config, container in
		let identifier = container.decode(String.self, forKey: .uniqueIdentifier, default: "")
		if identifier.isEmpty == false {
			config.uniqueIdentifier = identifier
		}
	}, encode: { config, container in
		try container.encode(config.uniqueIdentifier, forKey: .uniqueIdentifier)
	})

	/// Written as empty when there is none. An absent key takes the user's
	/// default away nickname, which is not what a cleared field asks for.
	static let awayNickname = Self(key: .awayNickname, decode: { config, container in
		config.awayNickname = container.decodeOptional(String.self, forKey: .awayNickname) ?? config.awayNickname
	}, encode: { config, container in
		try container.encode(config.awayNickname ?? "", forKey: .awayNickname)
	})

	/// Stored as the wire name, in whatever case it was written. A name this
	/// build does not speak reads as Automatic.
	static let saslMechanismPreference = Self(key: .saslMechanismPreference, decode: { config, container in
		config.saslMechanismPreference = container.decodeOptional(String.self, forKey: .saslMechanismPreference)
			.flatMap(SASLMechanism.init(wireName:))
	}, encode: { config, container in
		try container.encodeIfPresent(config.saslMechanismPreference?.wireName, forKey: .saslMechanismPreference)
	})
}
