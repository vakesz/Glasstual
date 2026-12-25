// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Every setting the IRC layer reads, taken once and handed to the sessions.

 The values are a snapshot rather than live lookups so that the connection code
 has one place to read from and tests can hand it a different one. `ChatSession`
 rebuilds the snapshot whenever the defaults store reports a write, which is the
 only way any of these values can change.

 What it deliberately does not cover: the stored collections and identity
 defaults the IRC layer reads from their declaration directly — the connection
 list, the STS policies and the identity a fresh `ServerConfig` starts from.
 Those are read once at the point they are persisted or seeded, not branched
 on per line, so a snapshot of them would only be a second copy to keep in
 step. */
nonisolated struct ChatSettings: Sendable, Equatable {
	// MARK: Connection

	var autojoinDelayAfterIdentification: TimeInterval = 0
	var autojoinOnInvite = false
	var rejoinOnKick = false
	var disconnectOnSleep = false
	/// Holds off idle system sleep while a server is logged in.
	var preventSleepWhileConnected = false
	/// Whether App Nap is disabled for the connection service.
	var appSleepDisabled = false
	var awayOnScreenSleep = false
	var awayOnIdle = false
	var idleAwayMinutes = IdleAwayDecision.defaultMinutes
	/// The away comment while idle. Empty means the localized default.
	var idleAwayMessage = ""
	var enableEchoMessageCapability = false
	var requestChatHistory = true
	var synchronizeReadMarkers = true
	var showChannelContextMessagesInChannel = true
	var discoverMissedDirectMessages = true
	/// The IRCv3 capabilities the user switched off, by wire name. Empty means
	/// every capability the registry knows is available.
	var disabledCapabilities: Set<String> = []
	var remembersDirectConversations = false
	var trackUserAwayStatusMaximumChannelSize: UInt = 0

	// MARK: Messages

	var removeAllFormatting = false
	var showJoinLeave = false
	var displayServerMOTD = false
	var replyToCTCPRequests = false
	/// Whether a CTCP `VERSION` reply names the version number as well as
	/// the application.
	var ctcpRevealsClientVersion = false
	/// What a CTCP `USERINFO` query is answered with. Empty by default: the
	/// real name is shown to the server already, and any peer may ask.
	var ctcpUserInfoReply = ""
	var masqueradeCTCPVersion: String?
	var locationToSendNotices: NoticeSendLocation = .selectedConversation
	var sendTypingNotifications = false
	var displayTypingNotifications = true
	var giveFocusOnMessageCommand = false
	var autoAddUnreadMarker = false
	var defaultKickMessage = ""
	var irCopDefaultKillMessage = ""
	var banFormat: HostmaskBanFormat = .whnin

	// MARK: Commands that fan out across connections

	var amsgAllConnections = false
	var awayAllConnections = false
	var nickAllConnections = false
	var clearAllConnections = false

	// MARK: Presentation

	/// Whether questions open as dialogs or appear in the conversation, and
	/// whether editors open as sheets or as a command in the message field.
	var interactionStyle: InteractionStyle = .dialogs
	var displayPublicMessageCountOnDockBadge = false
	var memberListSortFavorsServerStaff = false
	var disableNicknameColorHashing = false
	/// Whether names, pictures and colours set on the server are shown.
	var showsServerProfiles = true
	var soundIsMuted = false
	var notifyAboutMentions = false
	var notifyAboutChannelMessages = false
	var postNotificationsWhileInFocus = false

	// MARK: Highlights

	var highlightCurrentNickname = false
	var highlightMatchingMethod: NicknameHighlightMatchMode = .partial
	var highlightMatchKeywords: [String] = []
	var highlightExcludeKeywords: [String] = []

	// MARK: Logging and transfers

	var logToDiskIsEnabled = false
	/// A security-scoped bookmark for the folder the user picked for
	/// transcripts. Empty means no folder was chosen.
	var transcriptFolderBookmark = Data()
	var developerModeEnabled = false
	var fileTransferRequestReplyAction: FileTransferRequestBehavior = .ignore
	var fileTransferPortRangeStart: UInt16 = 0
	var fileTransferPortRangeEnd: UInt16 = 0
	var fileTransferIPAddressInterfaceName: String?
	var fileTransferAcceptsSecureOffers = true
	var fileTransferOffersAreSecure = false
	var fileTransferRequiresPeerCertificate = false
	var fileTransferAllowsPrivateNetworkPeers = false
	var xdccRequestsAreKnownPeers = false

	init() {}
}
