// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** When a menu command may run and how its item looks.

 One value holds all of it, so a command cannot be known to one part of the
 menus and forgotten by another. ``MenuItemValidator`` reads the requirements
 and the scope, ``MenuContextualVisibility`` the visibility, and
 ``MenuPresentation`` the symbol. What depends on the clicked item or changes
 its title is decided in the validator. */
struct MenuCommandRule {
	/// What has to be in front for the command to run.
	enum Scope {
		/// A title in the menu bar. Always enabled: disabling one would hide
		/// every command beneath it.
		case menuTitle
		/// Runs from launch on, whatever is in front.
		case always
		/// Runs whatever window is in front, once launching has finished.
		case application
		/// Runs on what the main window shows, so that window has to answer.
		case mainWindow
	}

	/// What happens to the item when the command does not apply.
	enum Visibility {
		/// Dimmed in the menu bar and left out of a context menu.
		case standard
		/// Dimmed in a context menu too, where people expect to find it.
		case dimmedInContextMenus
		/// One of two states of one command. The validator hides the state that
		/// does not apply.
		case paired
		/// Never shown: the item exists for its key equivalent.
		case keyOnly
	}

	var requirements: MenuCommandRequirement = []
	var scope: Scope = .mainWindow
	/// Whether the command puts something on the main window, which a sheet
	/// already there would block.
	var needsFreeMainWindow = false
	var visibility: Visibility = .standard
	/** Whether the command palette offers the command.

	 A command that acts on whatever holds the keyboard or on the front window
	 would act on the palette itself. */
	var isSearchable = true
	/** The SF Symbol drawn next to the command, if it takes one.

	 Only a few key commands carry one, each group all or none: what a
	 connection, a channel, a conversation and a member are mainly for. AppKit
	 draws its own for the standard commands. */
	var symbol: String?
}

extension MenuCommand {
	var rule: MenuCommandRule {
		switch self {
		// Menu bar titles
		case .applicationMenu, .fileMenu, .editMenu, .formatMenu, .viewMenu, .serverMenu,
		     .channelMenu, .queryMenu, .navigationMenu, .windowMenu, .helpMenu:
			.init(scope: .menuTitle, isSearchable: false)
		// Application
		case .about, .settings, .quit, .mainWindow, .glasstualHelp, .welcome:
			.init(scope: .always)
		case .closeWindow, .printLog:
			.init(scope: .always, isSearchable: false)
		case .paste:
			.init(scope: .always, visibility: .dimmedInContextMenus, isSearchable: false)
		case .muteNotifications, .muteNotificationSounds, .appearanceSystem, .appearanceLight, .appearanceDark,
		     .browseTranscriptLogs, .fileTransfers, .findInAllConversations,
		     .connectToHelpChannel, .connectToTestingChannel, .bringAllToFront, .navigationChannelList:
			.init(scope: .application)
		case .commandPalette:
			.init(scope: .application, isSearchable: false)
		case .addServer, .importSettings, .exportSettings:
			.init(scope: .application, needsFreeMainWindow: true)
		case .goToConversation:
			.init(scope: .application, needsFreeMainWindow: true, isSearchable: false)
		case .viewLogs:
			.init(requirements: .writingTranscripts, scope: .application)
		case .addressBook:
			.init(requirements: .session, scope: .application)
		case .mentions:
			.init(requirements: .loggingHighlights, scope: .application)
		// Items AppKit or a text view answers, and submenu titles
		case .services, .hideApplication, .hideOthers, .showAll, .undo, .redo, .delete, .selectAll,
		     .find, .enterFullScreen, .minimize, .zoom, .navigationServers, .navigationChannels:
			.init()
		case .cut, .copy:
			.init(visibility: .dimmedInContextMenus)
		// Main window and transcript
		case .toggleSidebar, .sortChannelList, .resetWindow, .searchChannels:
			.init()
		case .toggleMemberList:
			.init(requirements: [.loggedIn, .channel])
		case .findText, .findNext, .findPrevious, .setUnreadMarker, .gotoUnreadMarker, .markAllRead,
		     .clearScrollback, .increaseFont, .decreaseFont, .actualSize, .jumpToCurrentSession, .jumpToPresent:
			.init(requirements: .transcript)
		case .increaseFontUnshifted:
			.init(requirements: .transcript, visibility: .keyOnly, isSearchable: false)
		case .useSelectionForFind, .webSearch, .transcriptDictionary:
			.init(requirements: [.transcript, .selection])
		case .nextHighlight, .previousHighlight:
			.init(requirements: .highlightedLines)
		case .moveBackward, .moveForward, .previousSelection, .nextServer, .previousServer,
		     .nextActiveServer, .previousActiveServer, .nextChannel, .previousChannel,
		     .nextActiveChannel, .previousActiveChannel, .nextUnreadChannel, .previousUnreadChannel:
			.init(requirements: .session)
		case .transcriptChannelMenu:
			.init(requirements: .channel)
		case .transcriptReply, .transcriptReact:
			.init(requirements: [.session, .notConsole, .messageTags])
		case .transcriptReplyPrivately:
			.init(requirements: [.channel, .channelContext])
		case .transcriptShowOriginalMessage:
			.init()
		case .channelNameJoinChannel:
			.init(symbol: "arrow.right.circle")
		case .copyLinkURL:
			.init(symbol: "link")
		// Server
		case .connect:
			.init(requirements: .session, visibility: .paired, symbol: "bolt")
		case .connectWithoutProxy:
			.init(requirements: .session, visibility: .paired, symbol: "bolt.badge.clock")
		case .disconnect:
			.init(requirements: .session, visibility: .paired, symbol: "bolt.slash")
		case .cancelReconnect:
			.init(requirements: .session, symbol: "xmark.circle")
		case .channelList, .changeNickname:
			.init(requirements: .loggedIn)
		case .signInAgainWithSASL, .registerAccount, .deleteServer, .serverProperties:
			.init(requirements: .session)
		case .duplicateServer:
			.init(requirements: .duplicable)
		// Channel and conversation
		case .toggleFavorite:
			.init(requirements: .channelOrDirect, symbol: "pin")
		case .conversationNotifications, .notifyAllMessages, .notifyMentionsOnly, .muteForOneHour,
		     .muteForEightHours, .muteUntilTomorrow, .muteUntilTurnedOff, .unmuteConversation:
			.init(requirements: .channelOrDirect)
		case .uploadFile:
			.init(requirements: [.loggedIn, .channelOrDirect, .fileHost])
		case .joinChannel:
			.init(requirements: .joinable, visibility: .paired, symbol: "arrow.right.square")
		case .leaveChannel:
			.init(requirements: .joined, visibility: .paired, symbol: "arrow.left.square")
		case .closeQuery:
			.init(requirements: .notChannel, symbol: "xmark")
		case .addChannel:
			.init(requirements: .session)
		case .deleteChannel, .channelProperties:
			.init(requirements: .channel)
		case .viewChannelLogs:
			.init(requirements: [.conversation, .writingTranscripts])
		case .queryLogs:
			.init(requirements: [.direct, .writingTranscripts])
		case .modifyTopic:
			.init(requirements: .canModifyTopic)
		case .modes, .channelModeManageAll, .channelModeModerated, .channelModeInviteOnly:
			.init(requirements: .canChangeModes)
		case .bans:
			.init(requirements: .joined)
		case .banExceptions:
			.init(requirements: [.joined, .banExceptionList])
		case .inviteExceptions:
			.init(requirements: [.joined, .inviteExceptionList])
		case .quiets:
			.init(requirements: [.joined, .quietList])
		case .copyChannelIdentifier:
			.init(requirements: .conversation)
		// Members
		case .whois:
			.init(requirements: .activeMembers, symbol: "info.circle")
		case .ctcp, .ctcpSendFile, .ctcpSendFileSecurely, .ctcpPing, .ctcpTime,
		     .ctcpClientInfo, .ctcpVersion, .ctcpFinger, .ctcpUserInfo:
			.init(requirements: .activeMembers)
		case .ircOperator, .operatorSetVirtualHost, .operatorKill, .operatorShun, .operatorGline:
			.init(requirements: [.activeMembers, .ircOperator])
		case .startDirectConversation:
			.init(requirements: .channelManagement, symbol: "bubble.left")
		case .messagePrivatelyInChannel:
			.init(requirements: [.channelManagement, .channelContext], symbol: "lock")
		case .inviteTo:
			.init(requirements: [.channelManagement, .otherChannelExists])
		case .changeColor, .ban, .banAccount, .kick, .kickban,
		     .giveOp, .giveHalfop, .giveVoice, .takeOp, .takeHalfop, .takeVoice:
			.init(requirements: .channelManagement)
		case .addIgnore, .modifyIgnore, .removeIgnore:
			.init(requirements: [.session, .notConsole])
		case .muteUser, .unmuteUser:
			.init(requirements: [.session, .notConsole], visibility: .paired)
		}
	}
}
