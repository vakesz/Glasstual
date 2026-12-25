// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Every command the application's menus can issue.

 The case name is the identifier an item carries in `NSMenuItem.identifier`,
 which makes it the item's accessibility identifier too.

 One command is one case, however many menus offer it: Copy in the transcript's
 menu and Copy in the Edit menu are the same command in two places. The title,
 the key equivalent and the menu it hangs in belong to ``MenuGraph/Entry``;
 when it may run belongs to ``MenuCommandRule``. */
enum MenuCommand: String, CaseIterable, Sendable {
	// Menu bar titles
	case applicationMenu
	case fileMenu
	case editMenu
	case formatMenu
	case viewMenu
	case serverMenu
	case channelMenu
	case queryMenu
	case navigationMenu
	case windowMenu
	case helpMenu

	// Application
	case about
	case settings
	case services
	case hideApplication
	case hideOthers
	case showAll
	case quit
	case muteNotifications
	case muteNotificationSounds

	// File
	case addServer
	case closeWindow
	case importSettings
	case exportSettings
	case viewLogs
	case printLog

	// Edit
	case undo
	case redo
	case cut
	case copy
	case paste
	case delete
	case selectAll
	case find
	case findText
	case findNext
	case findPrevious
	case useSelectionForFind
	case findInAllConversations

	// View
	case toggleSidebar
	case toggleMemberList
	case setUnreadMarker
	case gotoUnreadMarker
	case markAllRead
	case clearScrollback
	case sortChannelList
	case increaseFont
	/// Command-= without Shift, which zooms like the Command-+ the View menu shows.
	case increaseFontUnshifted
	case decreaseFont
	case actualSize
	case appearanceSystem
	case appearanceLight
	case appearanceDark
	case enterFullScreen

	// Server
	case connect
	case connectWithoutProxy
	case disconnect
	case cancelReconnect
	case channelList
	case changeNickname
	case signInAgainWithSASL
	case registerAccount
	case duplicateServer
	case deleteServer
	case serverProperties

	// Channel
	case toggleFavorite
	case conversationNotifications
	case notifyAllMessages
	case notifyMentionsOnly
	case muteForOneHour
	case muteForEightHours
	case muteUntilTomorrow
	case muteUntilTurnedOff
	case unmuteConversation
	case uploadFile
	case joinChannel
	case leaveChannel
	case addChannel
	case deleteChannel
	case viewChannelLogs
	case modifyTopic
	case modes
	case channelModeModerated
	case channelModeInviteOnly
	case channelModeManageAll
	case bans
	case banExceptions
	case inviteExceptions
	case quiets
	case channelProperties
	case copyChannelIdentifier

	// Conversation
	case closeQuery
	case queryLogs

	// Go
	case navigationServers
	case nextServer
	case previousServer
	case nextActiveServer
	case previousActiveServer
	case navigationChannels
	case nextChannel
	case previousChannel
	case nextActiveChannel
	case previousActiveChannel
	case nextUnreadChannel
	case previousUnreadChannel
	case moveBackward
	case moveForward
	case previousSelection
	case nextHighlight
	case previousHighlight
	case jumpToCurrentSession
	case jumpToPresent
	case navigationChannelList
	/// One conversation in Go ▸ Conversations.
	case goToConversation
	case searchChannels
	case commandPalette

	// Window
	case minimize
	case zoom
	case resetWindow
	case mainWindow
	case addressBook
	case mentions
	case browseTranscriptLogs
	case fileTransfers
	case bringAllToFront

	// Help
	case glasstualHelp
	case connectToHelpChannel
	case connectToTestingChannel
	case welcome

	// Transcript context menus
	case transcriptDictionary
	case webSearch
	case transcriptChannelMenu
	case channelNameJoinChannel
	case copyLinkURL
	case transcriptReply
	case transcriptReplyPrivately
	case transcriptReact
	/// Offered on a line that replies to another.
	case transcriptShowOriginalMessage

	// Member menu
	case startDirectConversation
	case messagePrivatelyInChannel
	case whois
	case inviteTo
	case muteUser
	case unmuteUser
	case addIgnore
	case modifyIgnore
	case removeIgnore
	case changeColor
	case giveOp
	case giveHalfop
	case giveVoice
	case takeOp
	case takeHalfop
	case takeVoice
	case ban
	case banAccount
	case kick
	case kickban
	case ctcp
	case ctcpSendFile
	case ctcpSendFileSecurely
	case ctcpPing
	case ctcpTime
	case ctcpClientInfo
	case ctcpVersion
	case ctcpFinger
	case ctcpUserInfo
	case ircOperator
	case operatorSetVirtualHost
	case operatorKill
	case operatorShun
	case operatorGline
}

extension MenuCommand {
	/// The level the command picks for the conversation.
	var notificationLevel: NotificationLevel? {
		switch self {
		case .notifyAllMessages: .allMessages
		case .notifyMentionsOnly: .mentions
		default: nil
		}
	}

	/// The mute the command starts.
	var muteDuration: MuteDuration? {
		switch self {
		case .muteForOneHour: .oneHour
		case .muteForEightHours: .eightHours
		case .muteUntilTomorrow: .untilTomorrow
		case .muteUntilTurnedOff: .untilTurnedOff
		default: nil
		}
	}

	/// The preference selected by an appearance command, shared by validation and execution.
	var preferredAppearance: PreferredAppearance? {
		switch self {
		case .appearanceSystem: .inherited
		case .appearanceLight: .light
		case .appearanceDark: .dark
		default: nil
		}
	}

	/// Unmute names the end of a timed mute.
	@MainActor static func unmuteTitle(for mute: NotificationMute) -> String {
		guard case let .until(end) = mute else { return String(localized: .MainWindow.menuNotificationsUnmute) }
		return String(localized: .MainWindow.menuNotificationsUnmuteEnding(DateFormatting.upcoming(end)))
	}

	/// The sidebar item names what the click will do, so its
	/// title flips with the sidebar's state.
	static func sidebarTitle(isVisible: Bool) -> String {
		isVisible
			? String(localized: .MainWindow.hideServerList)
			: String(localized: .MainWindow.showServerList)
	}

	/// The same for the member list.
	static func memberListTitle(isVisible: Bool) -> String {
		isVisible
			? String(localized: .MainWindow.dynamicViewWindowMenuHideMemberList)
			: String(localized: .MainWindow.showMemberList)
	}
}

extension AccessibilityIdentifier {
	/// The identifier of the menu item that issues `command`.
	static func menu(_ command: MenuCommand) -> String {
		menu(command.rawValue)
	}
}
