// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// What an archived field may hold.
nonisolated enum SettingsArchiveField: Sendable {
	case text, flag, unsigned, port, real, bytes, texts
	/// The state of one Mac at one moment. An archive that holds it is read as
	/// if it did not.
	case momentary
	/// A list of records with identifiers of their own.
	case records(SettingsArchiveRecord)
	case nested(SettingsArchiveRecord)
}

/** One kind of record in an archived connection.

 Its fields are the `CodingKeys` of the model it stands for, and every key
 states what it may hold in an exhaustive switch, so a field added to a model
 does not compile until the archive says how to check it. */
nonisolated enum SettingsArchiveRecord: Sendable {
	case session, server, channel, highlight, ignore, binding, profile

	/// The field that tells records of this kind apart, for the kinds that are
	/// listed rather than nested.
	var identifierName: String? {
		switch self {
		case .session: ServerConfig.CodingKeys.uniqueIdentifier.rawValue
		case .server: ServerEndpoint.CodingKeys.uniqueIdentifier.rawValue
		case .channel: ConversationConfig.CodingKeys.uniqueIdentifier.rawValue
		case .highlight: HighlightMatchCondition.CodingKeys.uniqueIdentifier.rawValue
		case .ignore: AddressBookEntry.CodingKeys.uniqueIdentifier.rawValue
		case .binding, .profile: nil
		}
	}

	/// What the named field holds, or `nil` for a name the model does not declare.
	func field(named name: String) -> SettingsArchiveField? {
		switch self {
		case .session: ServerConfig.CodingKeys(rawValue: name)?.archiveField
		case .server: ServerEndpoint.CodingKeys(rawValue: name)?.archiveField
		case .channel: ConversationConfig.CodingKeys(rawValue: name)?.archiveField
		case .highlight: HighlightMatchCondition.CodingKeys(rawValue: name)?.archiveField
		case .ignore: AddressBookEntry.CodingKeys(rawValue: name)?.archiveField
		case .binding: BouncerNetworkBinding.CodingKeys(rawValue: name)?.archiveField
		case .profile: ServerProfilePreference.CodingKeys(rawValue: name)?.archiveField
		}
	}
}

private nonisolated extension ServerConfig.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .uniqueIdentifier, .connectionName, .sidebarColor, .sidebarIcon, .nickname, .awayNickname, .username, .realName,
		     .saslMechanismPreference, .proxyAddress, .proxyUsername, .normalLeavingComment, .sleepModeLeavingComment,
		     .ctcpVersionReply: .text
		case .dictionaryVersion, .addressType, .proxyType, .cipherSuites, .primaryEncoding, .fallbackEncoding,
		     .floodControlDelayTimerInterval, .floodControlMaximumMessages: .unsigned
		case .proxyPort: .port
		case .autojoinDelayAfterConnectCommands, .lastMessageServerTime: .real
		case .identityClientSideCertificate: .bytes
		case .alternateNicknames, .loginCommands: .texts
		case .serverList: .records(.server)
		case .conversationList: .records(.channel)
		case .highlightList: .records(.highlight)
		case .ignoreList: .records(.ignore)
		case .usesSASL, .saslUsesOnlyPreferredMechanism, .saslReauthenticatesAutomatically,
		     .saslAuthenticationDisableExternalMechanism, .sendAuthenticationRequestsToUserServ,
		     .validateServerCertificateChain, .autoConnect, .autoReconnect, .autoSleepModeDisconnect,
		     .performDisconnectOnReachabilityChange, .performPongTimer, .performDisconnectOnPongTimer,
		     .disconnectOnSASLFailure, .autojoinWaitsForNickServ, .autojoinWaitsForConnectCommands,
		     .hideAutojoinDelayedWarnings, .sendWhoCommandRequestsToChannels, .setInvisibleModeOnConnect,
		     .runConnectCommandsSilently, .sidebarItemExpanded, .zncIgnoreConfiguredAutojoin,
		     .zncIgnorePlaybackNotifications, .zncIgnoreUserNotifications, .zncOnlyPlaybackLatest,
		     .bouncerDiscoversNetworks, .bouncerHidesParent: .flag
		case .bouncerNetwork: .nested(.binding)
		case .serverProfile: .nested(.profile)
		}
	}
}

private nonisolated extension ServerEndpoint.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .uniqueIdentifier, .serverAddress, .transport, .webSocketPath: .text
		case .serverPort: .port
		case .prefersSecuredConnection: .flag
		}
	}
}

private nonisolated extension ConversationConfig.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .uniqueIdentifier, .name, .label, .defaultModes, .defaultTopic, .generalEventMessageDisplay,
		     .notificationLevel: .text
		case .mutedUntil: .momentary
		case .type: .unsigned
		case .autoJoin, .ignoreGeneralEventMessages, .ignoreHighlights, .inlineMediaDisabled, .inlineMediaEnabled,
		     .pushNotifications, .showsUnreadCount, .isFavorite: .flag
		}
	}
}

private nonisolated extension HighlightMatchCondition.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .uniqueIdentifier, .matchKeyword, .matchChannelId: .text
		case .matchIsExcluded: .flag
		}
	}
}

private nonisolated extension AddressBookEntry.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .uniqueIdentifier, .hostmask: .text
		case .entryType: .unsigned
		case .ignoreClientToClientProtocol, .ignoreFileTransferRequests, .ignoreGeneralEventMessages, .ignoreInlineMedia,
		     .ignoreNoticeMessages, .ignorePrivateMessageHighlights, .ignorePrivateMessages, .ignorePublicMessageHighlights,
		     .ignorePublicMessages, .muteMessages, .trackUserActivity: .flag
		}
	}
}

private nonisolated extension BouncerNetworkBinding.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .parentIdentifier, .networkIdentifier: .text
		case .isRemoved: .flag
		}
	}
}

private nonisolated extension ServerProfilePreference.CodingKeys {
	var archiveField: SettingsArchiveField {
		switch self {
		case .displayName, .avatar, .color, .pronouns, .status, .homepage: .text
		}
	}
}
