// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** How a connection's configuration is spelled on disk.

 Every key is the name of the property it sets. They are declared rather than
 synthesized so that renaming a property is a deliberate act: the stored session
 list and every exported configuration are keyed by these strings.
 ``ServerConfigCodingField`` says how each one is read and written. */
nonisolated extension ServerConfig {
	enum CodingKeys: String, CodingKey, CaseIterable {
		case dictionaryVersion
		case uniqueIdentifier
		case connectionName
		case sidebarColor
		case sidebarIcon
		case nickname
		case awayNickname
		case username
		case realName
		case alternateNicknames
		case usesSASL
		case saslMechanismPreference
		case saslUsesOnlyPreferredMechanism
		case saslReauthenticatesAutomatically
		case saslAuthenticationDisableExternalMechanism
		case sendAuthenticationRequestsToUserServ
		case identityClientSideCertificate

		case serverList
		case addressType
		case connectionPrefersIPv4
		case proxyType
		case proxyAddress
		case proxyPort
		case proxyUsername
		case cipherSuites
		case validateServerCertificateChain
		case primaryEncoding
		case fallbackEncoding

		case autoConnect
		case autoReconnect
		case autoSleepModeDisconnect
		case performDisconnectOnReachabilityChange
		case performPongTimer
		case performDisconnectOnPongTimer
		case disconnectOnSASLFailure

		case autojoinWaitsForNickServ
		case autojoinWaitsForConnectCommands
		case autojoinDelayAfterConnectCommands
		case hideAutojoinDelayedWarnings
		case hideNetworkUnavailabilityNotices
		case sendWhoCommandRequestsToChannels
		case setInvisibleModeOnConnect
		case runConnectCommandsSilently
		case sidebarItemExpanded
		case zncIgnoreConfiguredAutojoin
		case zncIgnorePlaybackNotifications
		case zncIgnoreUserNotifications
		case zncOnlyPlaybackLatest
		case bouncerDiscoversNetworks
		case bouncerHidesParent
		case bouncerNetwork

		case normalLeavingComment
		case sleepModeLeavingComment
		case ctcpVersionReply
		case loginCommands
		case floodControlDelayTimerInterval
		case floodControlMaximumMessages
		case lastMessageServerTime
		case serverProfile

		case conversationList
		case highlightList
		case ignoreList
	}

	/** What a key falls back to on both sides of the archive.

	 A decoder assumes these when a key is absent and an encoder leaves out a
	 value that matches one, so the two halves have to agree exactly. They are
	 the property initialisers rather than a second set of literals, which is
	 what makes a changed default reach the archive as one change.

	 The four identity fields are cleared: ``init`` seeds them from the user's
	 settings, which is neither a stored default nor stable for the life of
	 the process. Nothing measures against them — decode falls back to the live
	 values and encode always writes them. */
	static let codingDefaults: ServerConfig = {
		var defaults = ServerConfig()
		defaults.nickname = ""
		defaults.awayNickname = nil
		defaults.username = ""
		defaults.realName = ""
		return defaults
	}()

	init(from decoder: any Decoder) throws {
		self.init()

		let container = try decoder.container(keyedBy: CodingKeys.self)

		for field in ServerConfigCodingField.all {
			field.decode(&self, container)
		}
	}

	/** Writes the configuration.

	 A setting sitting on its default is left out entirely, so a stored session
	 list re-encodes to exactly what is on disk and a key added later cannot
	 rewrite every configuration. The keychain-backed secrets are never part of
	 the output. */
	func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)

		try container.encode(ServerConfigDefaults.dictionaryVersion, forKey: .dictionaryVersion)

		for field in ServerConfigCodingField.all {
			try field.encode(self, &container)
		}
	}
}
