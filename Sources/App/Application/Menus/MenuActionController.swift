// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

/** The menus the application shows, and every command they issue.

 The menu items target this object, so a command is the `@objc` method the item
 sends and nothing else: no forwarder stands in front of it. ``MenuGraph``
 gives each item its title, key and selector, and ``validateMenuItem(_:)``
 decides whether it may run from the ``MenuCommandRule`` of the item's
 ``MenuCommand``.

 What a command acts on, whether it may run and how a sheet it raises is put on
 screen are three questions of their own: ``MenuContextResolver``,
 ``MenuItemValidator`` and ``MenuSheetPresenter`` answer them, and what is left
 here is the AppKit target the items send to. */
@MainActor
final class MenuActionController: NSObject, NSMenuDelegate, NSMenuItemValidation {
	// MARK: - The menus themselves

	/* AppKit pops these up, and `MenuGraph` fills them. */
	var transcriptChannelNameMenu = NSMenu()
	var transcriptGeneralMenu = NSMenu()
	var transcriptURLMenu = NSMenu()
	var dockMenu = NSMenu()
	var mainMenuNavigationConversationListMenu = NSMenu()
	var mainMenuChannelMenu = NSMenu()
	var mainMenuDirectMenu = NSMenu()
	var mainMenuServerMenuItem: NSMenuItem?
	var mainMenuFormatMenuItem: NSMenuItem?
	var sidebarNoSelectionMenu = NSMenu()
	var userControlMenu = NSMenu()

	/// What the commands open, send and save through.
	let services: AppServices

	/// What every command here acts on, and the menu session that freezes it.
	let context: MenuContextResolver

	/// Whether a command may run, asked of the same context the command reads.
	/// It carries no state of its own, so it is made where it is asked.
	var validator: MenuItemValidator {
		MenuItemValidator(
			context: context,
			applicationState: services.applicationState,
			notificationsAreMuted: { [services] in services.notifications.areNotificationsDisabled }
		)
	}

	/// The sheets and windows the commands raise.
	var sheets: MenuSheetPresenter {
		MenuSheetPresenter(services: services)
	}

	var serverDuplicationTasks: [UUID: Task<Void, Never>] = [:]

	init(services: AppServices) {
		self.services = services
		context = MenuContextResolver(mainWindowSource: { services.requiredMainWindow })
		super.init()
		MenuGraph.install(on: self)
	}

	var mainWindow: MainWindow {
		services.requiredMainWindow
	}

	/// The connections the menu acts on. They are set once the application has finished
	/// launching, which is before any menu command can run.
	var chatSession: ChatSession? {
		services.chatSession
	}

	/// AppKit asks the item's target, which is this object: the menu controller
	/// is the menus' delegate, and a delegate is not consulted about
	/// enablement.
	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		/* The Dock menu is used while the application is in the background,
		 when the main window answers for no command; its conversation entries
		 name their own target. */
		if isDockConversationItem(menuItem) {
			return true
		}
		let isAvailable = validator.validate(menuItem)
		/* Context menus leave out what does not apply; the menu bar dims it.
		 See ``MenuContextualVisibility``. */
		let isContextual = MenuContextualVisibility.isContextual(menuItem.menu, menuBar: NSApp.mainMenu, dock: dockMenu)
		MenuContextualVisibility.settle(menuItem, isAvailable: isAvailable, isContextual: isContextual)
		if isContextual, let menu = menuItem.menu {
			MenuContextualVisibility.hideRedundantSeparators(in: menu)
		}
		return isAvailable
	}
}

// MARK: - Dropped files

extension MenuActionController {
	/// Whether a drop on the transcript has anywhere to go: to the person on
	/// the other side of a one-to-one conversation, or from a channel to the
	/// server's file host, if it has one. The transcript highlights itself from
	/// this, so the highlight and the drop agree.
	var acceptsDroppedFiles: Bool {
		guard let session = context.selectedSession, let conversation = context.selectedConversation
		else { return false }
		return session.isLoggedIn && (conversation.isDirect || FileUploads.isAvailable(in: conversation))
	}

	/** Asks before doing anything with dropped files: a drop is easy to make by
	 accident. The sheet names the files and where they go; nothing is sent
	 until it is accepted. */
	func sendDroppedFilesToSelectedConversation(_ files: [String]) {
		guard acceptsDroppedFiles, let conversation = context.selectedConversation else { return }
		if conversation.isDirect {
			confirmSendDroppedFiles(files, to: conversation.name)
		} else {
			services.uploads.start(files.map { .file(URL(fileURLWithPath: $0)) }, in: conversation)
		}
	}

	/// The question asked before dropped files are sent to someone.
	static func dropSendRequest(names: [String], nickname: String) -> AlertRequest {
		AlertRequest(
			title: String(localized: .Prompts.dropSendTitle(names.formatted(.list(type: .and)), nickname)),
			body: String(localized: .Prompts.dropSendBody(nickname)),
			defaultButton: PromptStrings.Action.send,
			alternateButton: PromptStrings.Action.cancel,
			sensitivity: .security,
			keywords: [.default: .send, .alternate: .cancel]
		)
	}

	/** The same confirmation for a drop on a member row, whose recipient is the
	 member rather than the selected conversation. */
	func confirmSendDroppedFiles(_ files: [String], to nickname: String) {
		guard let session = context.selectedSession, session.isLoggedIn else { return }
		let names = files.map { URL(fileURLWithPath: $0).lastPathComponent }
		guard names.isEmpty == false else { return }

		services.prompts.present(
			Self.dropSendRequest(names: names, nickname: nickname),
			about: session.promptScope(in: context.selectedConversation, boundToConnection: false)
		) { [weak self] answer in
			guard answer.response == .default, let self,
			      context.selectedSession === session, session.isLoggedIn
			else { return }
			sendDroppedFiles(files, nickname: nickname)
		}
	}

	func sendDroppedFiles(_ files: [String], nickname: String) {
		guard let session = context.selectedSession, session.isLoggedIn else { return }
		for file in files {
			var isDirectory: ObjCBool = false
			guard FileManager.default.fileExists(atPath: file, isDirectory: &isDirectory),
			      isDirectory.boolValue == false
			else { continue }
			services.fileTransfers.offerSender(
				for: session, nickname: nickname, path: file, autoOpen: true,
				secure: session.environment.settings.fileTransferOffersAreSecure
			)
		}
	}
}

// MARK: - Navigation

extension MenuActionController {
	/// Shows the conversation or server a `glasstual://` link names by the
	/// identifier its sidebar row carries.
	func navigate(to url: URL) {
		showItem(withIdentifier: url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
	}

	/// Selects the sidebar row with `identifier` and brings the main window
	/// forward to show it. An unknown identifier changes nothing.
	func showItem(withIdentifier identifier: String) {
		guard let item = chatSession?.findItem(withId: identifier) else { return }
		mainWindow.select(item)
		ApplicationForeground.bringForward(mainWindow)
	}

	/// Shows one of the application's folders in the Finder.
	func revealInFinder(_ url: URL) {
		SystemHandoff.open(url)
	}

	/** Go ▸ Conversations, the list of every conversation.

	 No key equivalents: the list is ordered by where a conversation sits in the
	 sidebar, so a digit would name another one as soon as a server connected or
	 a channel was joined. The digits name windows in the Window menu. */
	func populateNavigationConversationList() {
		let menu = mainMenuNavigationConversationListMenu
		guard let chatSession else { return }
		menu.removeAllItems()
		for session in chatSession.sessions {
			let submenu = NSMenu()
			let sessionItem = NSMenuItem()
			sessionItem.title = session.name
			sessionItem.submenu = submenu
			for conversation in session.conversationList {
				let item = NSMenuItem(
					title: conversation.name,
					action: #selector(navigateToConversationInSidebar(_:)),
					keyEquivalent: ""
				)
				item.target = self
				item.command = .goToConversation
				// The identifier travels through the menu item's string payload.
				item.userInfoString = conversation.uniqueIdentifier
				submenu.addItem(item)
			}
			menu.addItem(sessionItem)
		}
	}

	@objc func navigateToConversationInSidebar(_ sender: NSMenuItem) {
		guard let identifier = sender.userInfoString else { return }
		showItem(withIdentifier: identifier)
	}

	/// The main window's handlers take the key event that asked for them; a menu
	/// item has none.
	@objc func performNavigationAction(_ sender: Any?) {
		guard context.selectedSession != nil, let menuItem = sender as? NSMenuItem else { return }

		switch menuItem.command {
		case .nextServer: mainWindow.selectNextServer(nil)
		case .previousServer: mainWindow.selectPreviousServer(nil)
		case .nextActiveServer: mainWindow.selectNextActiveServer(nil)
		case .previousActiveServer: mainWindow.selectPreviousActiveServer(nil)
		case .nextChannel: mainWindow.selectNextConversation(nil)
		case .previousChannel: mainWindow.selectPreviousConversation(nil)
		case .nextActiveChannel: mainWindow.selectNextActiveConversation(nil)
		case .previousActiveChannel: mainWindow.selectPreviousActiveConversation(nil)
		case .nextUnreadChannel: mainWindow.selectNextUnreadConversation(nil)
		case .previousUnreadChannel: mainWindow.selectPreviousUnreadConversation(nil)
		case .moveBackward: mainWindow.selectPreviousWindow(nil)
		case .moveForward: mainWindow.selectNextWindow(nil)
		case .previousSelection: mainWindow.selectPreviousSelection(nil)
		default: break
		}
	}

	@objc func onNextHighlight(_: Any?) {
		context.selectedViewController?.nextHighlight()
	}

	@objc func onPreviousHighlight(_: Any?) {
		context.selectedViewController?.previousHighlight()
	}

	@objc func jumpToCurrentSession(_: Any?) {
		context.selectedViewController?.jumpToCurrentSession()
	}

	@objc func jumpToPresent(_: Any?) {
		context.selectedViewController?.jumpToPresent()
	}
}

/** The menus the sidebar feeds. The chat session tells the controller when the
 shape of the sidebar changed rather than being called into. */
extension MenuActionController: ChatSessionPresenting {
	func chatSessionSidebarDidChange(_: ChatSession) {
		populateNavigationConversationList()
	}

	func chatSessionSettingsDidChange(_: ChatSession) {
		settingsChanged()
	}
}

/// The sheets the IRC layer raises.
extension MenuActionController: MenuPresenting {
	func toggleMuteOnNotificationSoundsShortcut(on muted: Bool) {
		setNotificationSoundsMuted(muted)
	}

	func showServerPropertiesSheet(for session: ServerSession, selection: ServerPropertiesDestination) {
		sheets.presentServerProperties(for: session, at: selection)
	}

	func showNicknameColorSheet(forNickname nickname: String) {
		showNicknameColorSheet(for: nickname)
	}
}
