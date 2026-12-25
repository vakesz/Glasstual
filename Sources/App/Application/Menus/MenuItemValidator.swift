// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import IRCProtocol

private enum MenuValidationConstants {
	static let maximumDictionaryLookupLength = 40
	static let maximumDictionaryMenuTitleLength = 25
	static let truncatedDictionaryMenuTitleLength = 24
}

/** Whether a menu command may be chosen.

 Availability is enablement, not visibility: a command the selection cannot
 carry out is dimmed where it always sits, so the menus keep their shape and
 stay learnable. The one exception is a pair of commands that are two states of
 the same thing — Connect and Disconnect, Join and Leave — where showing both
 would offer a choice that does not exist.

 It reads the same ``MenuContextResolver`` the commands do, which is what makes
 an item's enablement and its action answer the same question. What a command
 needs is its ``MenuCommandRule``; this adds what the clicked item decides, and
 settles the item's title, tick and hidden state. */
@MainActor
struct MenuItemValidator {
	let context: MenuContextResolver
	/// Whether the application has finished launching or is on its way out. Until
	/// there is one to ask, nothing may run.
	let applicationState: (any ApplicationStatePresenting)?
	let notificationsAreMuted: () -> Bool

	private var mainWindow: MainWindow {
		context.mainWindow
	}

	/// What the command would act on.
	var session: ServerSession? {
		context.selectedSession
	}

	var conversation: Conversation? {
		context.selectedConversation
	}

	func validate(_ menuItem: NSMenuItem) -> Bool {
		guard let applicationState, applicationState.applicationIsTerminating == false else { return false }

		return Self.isAvailable(
			command: menuItem.command,
			commandSpecificResult: validateCommand(menuItem),
			applicationIsLaunched: applicationState.applicationIsLaunched,
			mainWindowHasAttachedSheet: mainWindow.attachedSheet != nil,
			mainWindowIsFocused: mainWindowAnswers,
			hasExplicitMenuContext: context.hasExplicitMenuContext
		)
	}

	/** Whether the main window answers for the menu. While the application is
	 active, that is whether it is the main window. In the background AppKit
	 has no main window at all, so the window that becomes main again when the
	 application comes forward answers instead: Accessibility and scripting
	 clients drive the menu of an application that is not frontmost. */
	static func mainWindowAnswers(isMainWindow: Bool, applicationIsActive: Bool, isFrontmostWindow: Bool) -> Bool {
		applicationIsActive ? isMainWindow : isFrontmostWindow
	}

	private var mainWindowAnswers: Bool {
		Self.mainWindowAnswers(
			isMainWindow: mainWindow.isMainWindow,
			applicationIsActive: NSApp.isActive,
			isFrontmostWindow: NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain } === mainWindow
		)
	}

	/// Whether the command is available at all, given what is in front. Where
	/// the pointer sits plays no part. An item without a command is judged as
	/// one that acts on the main window.
	static func isAvailable(
		command: MenuCommand?,
		commandSpecificResult: Bool,
		applicationIsLaunched: Bool,
		mainWindowHasAttachedSheet: Bool,
		mainWindowIsFocused: Bool,
		hasExplicitMenuContext: Bool
	) -> Bool {
		guard commandSpecificResult else { return false }

		let rule = command?.rule ?? MenuCommandRule()
		return switch rule.scope {
		case .menuTitle, .always:
			true
		case .application:
			applicationIsLaunched && (rule.needsFreeMainWindow && mainWindowHasAttachedSheet) == false
		case .mainWindow:
			/* A contextual menu names the row it was opened on, which answers
			 for the main window whether or not the window is focused. */
			applicationIsLaunched && mainWindowHasAttachedSheet == false && (mainWindowIsFocused || hasExplicitMenuContext)
		}
	}

	/// Whether the selection and the clicked item allow the command, whatever
	/// window is in front. It also settles what the item says and shows.
	func validateCommand(_ item: NSMenuItem) -> Bool {
		guard let command = item.command else { return true }
		settlePresentation(of: item, for: command)
		let selection = MenuCommandContext(
			session: session,
			conversation: conversation,
			transcript: context.selectedViewController
		)
		return selection.satisfies(command.rule.requirements) && isAllowed(command, on: item)
	}

	/// The titles, ticks and hidden states that follow the selection.
	private func settlePresentation(of item: NSMenuItem, for command: MenuCommand) {
		switch command {
		case .closeWindow:
			item.title = closeWindowAnswer.title
		case .transcriptDictionary:
			item.title = dictionaryLookupAnswer.title
		case .webSearch:
			item.title = SystemWebSearch.menuTitle
		case .toggleSidebar:
			item.title = MenuCommand.sidebarTitle(isVisible: mainWindow.columnModel.isSidebarVisible)
		case .toggleMemberList:
			item.title = MenuCommand.memberListTitle(isVisible: mainWindow.columnModel.isMemberListVisible)
		case .toggleFavorite:
			item.title = String(localized: conversation?.config.isFavorite == true ? .Sidebar.unpinFavorite : .Sidebar.pinFavorite)
		case .notifyAllMessages, .notifyMentionsOnly:
			item.isTicked = conversation.map { $0.config.effectiveNotificationLevel == command.notificationLevel } ?? false
		case .muteUntilTurnedOff:
			item.isTicked = conversation?.config.notifications.mute == .untilTurnedOff
		case .unmuteConversation:
			item.title = MenuCommand.unmuteTitle(for: conversationMute)
		case .muteNotifications:
			item.isTicked = notificationsAreMuted()
		case .muteNotificationSounds:
			item.isTicked = SettingsKeys.Notifications.soundIsMuted.value
		case .appearanceSystem, .appearanceLight, .appearanceDark:
			item.isTicked = command.preferredAppearance == SettingsKeys.Appearance.preferredAppearance.value
		case .channelModeModerated:
			item.isTicked = context.channelModeIsSet("m")
		case .channelModeInviteOnly:
			item.isTicked = context.channelModeIsSet("i")
		case .connect, .connectWithoutProxy:
			item.isHidden = MenuServerActionRules(session: session).isConnected
		case .disconnect:
			item.isHidden = MenuServerActionRules(session: session).isConnected == false
		case .joinChannel:
			item.isHidden = isJoined
		case .leaveChannel:
			item.isHidden = isJoined == false
		case .muteUser:
			item.isHidden = memberIsMuted(for: item) == true
		case .unmuteUser:
			item.isHidden = memberIsMuted(for: item) != true
		default:
			break
		}
	}

	/// What a command needs beyond its rule's requirements: the state of the
	/// connection, the members it was opened on, or what holds the keyboard.
	private func isAllowed(_ command: MenuCommand, on item: NSMenuItem) -> Bool {
		switch command {
		case .closeWindow:
			closeWindowAnswer.isAvailable
		case .transcriptDictionary:
			dictionaryLookupAnswer.isAvailable
		case .paste:
			canPaste
		case .printLog:
			/* Any other window prints through its own responder chain. */
			mainWindow.isKeyWindow == false || context.selectedBackingView != nil
		case .connect:
			MenuServerActionRules(session: session).canConnect
		case .connectWithoutProxy:
			MenuServerActionRules(session: session).canConnectWithoutProxy
		case .disconnect:
			MenuServerActionRules(session: session).canDisconnect
		case .cancelReconnect:
			MenuServerActionRules(session: session).canCancelReconnect
		case .unmuteConversation:
			conversationMute != .off
		case .deleteServer:
			MenuServerActionRules(session: session).canDeleteServer
		case .signInAgainWithSASL:
			session?.sasl.canBeginReauthentication == true
		case .registerAccount:
			session?.accountRegistration.availability.isAvailable == true
		default:
			isAllowedForMembers(command, on: item)
		}
	}

	private var conversationMute: NotificationMute {
		conversation?.config.notifications.activeMute(at: .now) ?? .off
	}

	private var isJoined: Bool {
		ChannelActionPermissions(channel: conversation, session: session).isJoined
	}

	/** Paste applies to whatever holds the keyboard. The answer takes the same
	 branches as ``MenuActionController/paste(_:)``: the item is enabled wherever
	 the action has somewhere to put the text. */
	private var canPaste: Bool {
		let responder = NSApp.keyWindow?.firstResponder
		return MenuResponderCommandPolicy.canPaste(
			pasteboard: FileUploadPasteboard.kinds(on: .general),
			fieldTakesFiles: mainWindow.inputTextField?.uploads?.isAvailable() == true,
			responderIsEditableText: (responder as? NSText)?.isEditable == true,
			responderIsInInputBar: context.responderBelongsToInputBar(responder),
			hasInputField: mainWindow.isKeyWindow ? mainWindow.inputTextField != nil : false
		)
	}

	/// A title that says what the command would do, and whether it can.
	private typealias TitledAnswer = (title: String, isAvailable: Bool)

	private var closeWindowAnswer: TitledAnswer {
		let unavailable = (ApplicationStrings.closeWindow, false)
		guard let behavior = CloseWindowBehavior.resolve(
			action: SettingsKeys.Input.commandWKeyAction.value,
			isKeyWindow: mainWindow.isKeyWindow,
			hasSession: session != nil
		) else { return unavailable }

		switch behavior {
		case .performClose:
			return (ApplicationStrings.closeWindow, true)
		case .partConversation:
			guard let conversation else { return unavailable }
			return conversation.isChannel
				? (ApplicationStrings.leaveChannel, conversation.isActive)
				: (ApplicationStrings.closeQuery, true)
		case .disconnect:
			guard let session else { return unavailable }
			return (
				ApplicationStrings.disconnect(from: session.networkNameAlt),
				MenuServerActionRules(session: session).canDisconnect
			)
		case .terminate:
			return (ApplicationStrings.quitApplication, true)
		}
	}

	private var dictionaryLookupAnswer: TitledAnswer {
		let unavailable = (ApplicationStrings.lookUpInDictionary, false)
		guard let selection = context.selectedBackingView?.selection, selection.isEmpty == false,
		      selection.count <= MenuValidationConstants.maximumDictionaryLookupLength
		else { return unavailable }

		guard selection.count > MenuValidationConstants.maximumDictionaryMenuTitleLength else {
			return (ApplicationStrings.lookUpInDictionary(selection), true)
		}
		let truncated = selection
			.prefix(MenuValidationConstants.truncatedDictionaryMenuTitleLength)
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return (ApplicationStrings.lookUpInDictionary("\(truncated)…"), true)
	}
}

private extension NSMenuItem {
	/// A mode is ticked while it is in force.
	var isTicked: Bool {
		get { state == .on }
		set { state = newValue ? .on : .off }
	}
}
