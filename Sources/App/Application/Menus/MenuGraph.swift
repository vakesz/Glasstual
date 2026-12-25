// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// Owns the application's static menu graph. The conversation and member
/// entries that follow the sidebar are filled in by `MenuActionController`.
@MainActor
enum MenuGraph {
	/// Who answers an item's action.
	enum ActionTarget {
		/// The menu controller, which validates it as well.
		case controller
		/// The application object.
		case application
		/// Whatever has the keyboard: the item carries no target, so the
		/// first responder both validates and performs the action.
		case responder
	}

	struct Entry {
		let title: String
		let command: MenuCommand?
		let action: Selector?
		let target: ActionTarget
		let key: String
		let modifiers: NSEvent.ModifierFlags
		let isAlternate: Bool
		let children: [Entry]
		let isSeparator: Bool

		static func item(
			_ title: String,
			_ command: MenuCommand? = nil,
			_ action: Selector? = nil,
			target: ActionTarget = .controller,
			key: String = "",
			modifiers: NSEvent.ModifierFlags = .command,
			isAlternate: Bool = false,
			children: [Entry] = []
		) -> Entry {
			Entry(title: title, command: command, action: action, target: target, key: key,
			      modifiers: modifiers, isAlternate: isAlternate, children: children,
			      isSeparator: false)
		}

		static func separator() -> Entry {
			Entry(title: "", command: nil, action: nil, target: .controller, key: "", modifiers: [],
			      isAlternate: false, children: [], isSeparator: true)
		}
	}

	static func install(on controller: MenuActionController) {
		controller.sidebarNoSelectionMenu = contextMenu([
			.item(String(localized: .MainWindow.menuServerAddServer), .addServer, #selector(MenuActionController.addServer(_:))),
		], controller)
		controller.transcriptChannelNameMenu = contextMenu([
			.item(
				String(localized: .MainWindow.menuChannelJoin),
				.channelNameJoinChannel,
				#selector(MenuActionController.joinChannelClicked(_:))
			),
		], controller)
		controller.transcriptURLMenu = contextMenu([
			.item(String(localized: .MainWindow.menuTranscriptCopyUrl), .copyLinkURL, #selector(MenuActionController.copyURL(_:))),
		], controller)
		/* Conversations with something unread are inserted after the first item
		 each time the menu opens: `MenuActionController.menuNeedsUpdate(_:)`. */
		controller.dockMenu = contextMenu([
			.item(
				String(localized: .MainWindow.menuDockShowMainWindow),
				.mainWindow,
				#selector(MenuActionController.showMainWindow(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuMuteNotifications),
				.muteNotifications,
				#selector(MenuActionController.toggleMuteOnNotifications(_:))
			),
			.item(
				String(localized: .MainWindow.menuMuteNotificationSounds),
				.muteNotificationSounds,
				#selector(MenuActionController.toggleMuteOnNotificationSounds(_:))
			),
		], controller)
		controller.transcriptGeneralMenu = contextMenu(transcriptEntries, controller)
		controller.mainMenuChannelMenu = contextMenu(channelEntries, controller)
		controller.mainMenuDirectMenu = contextMenu(directEntries, controller)
		controller.userControlMenu = contextMenu(memberEntries, controller)

		let mainMenu = builtMainMenu(for: controller)
		controller.mainMenuServerMenuItem = mainMenu.item(for: .serverMenu)
		controller.mainMenuFormatMenuItem = mainMenu.item(for: .formatMenu)
		controller.mainMenuNavigationConversationListMenu =
			mainMenu.item(for: .navigationChannelList)?.submenu ?? NSMenu()

		/* The Channel and Conversation menus are installed once and stay
		 installed: a menu bar whose menus come and go with the selection is a
		 menu bar the reader cannot learn. Validation disables what the
		 selection cannot do. */
		mainMenu.item(for: .channelMenu)?.submenu = controller.mainMenuChannelMenu
		mainMenu.item(for: .queryMenu)?.submenu = controller.mainMenuDirectMenu

		MenuPresentation.apply(to: mainMenu)

		NSApp.mainMenu = mainMenu
		NSApp.servicesMenu = mainMenu.item(for: .services)?.submenu
		NSApp.helpMenu = mainMenu.item(for: .helpMenu)?.submenu
		/* The system's Window menu: AppKit adds Fill, Center, Move & Resize and
		 the tiling commands, and lists the open windows. The application's
		 named windows keep their numbered commands above that list, the way
		 Mail and Xcode keep theirs. */
		NSApp.windowsMenu = mainMenu.item(for: .windowMenu)?.submenu
	}

	/** A menu that is only ever popped up, never hung under a titled item.
	 AppKit draws no title for one, so it carries none to translate. */
	private static func contextMenu(_ entries: [Entry], _ controller: MenuActionController) -> NSMenu {
		menu("", entries, controller)
	}

	/** The menu graph as this factory builds it, before it is installed.

	 AppKit injects its own items -- Writing Tools, AutoFill, Emoji & Symbols,
	 Start Dictation -- into the Edit menu the moment `NSApp.mainMenu` is set, so
	 `NSApp.mainMenu` is the system's graph as much as this one's. A test that
	 asks what this factory decided asks for this. */
	static func builtMainMenu(for controller: MenuActionController) -> NSMenu {
		menu(String(localized: .MainWindow.menuBarApplication), mainMenuEntries, controller)
	}

	private static func menu(_ title: String, _ entries: [Entry], _ controller: MenuActionController) -> NSMenu {
		let result = NSMenu(title: title)
		result.delegate = controller
		for entry in entries {
			result.addItem(entry.isSeparator ? .separator() : item(for: entry, controller))
		}
		return result
	}

	private static func item(for entry: Entry, _ controller: MenuActionController) -> NSMenuItem {
		let item = NSMenuItem(title: entry.title, action: entry.action, keyEquivalent: entry.key)
		if entry.action != nil {
			item.target = switch entry.target {
			case .controller: controller
			case .application: NSApp
			case .responder: nil
			}
		}
		item.keyEquivalentModifierMask = entry.key.isEmpty && entry.isAlternate == false ? [] : entry.modifiers
		item.isAlternate = entry.isAlternate
		if entry.children.isEmpty == false || entry.command == .services {
			item.submenu = menu(entry.title, entry.children, controller)
		}
		item.command = entry.command
		if entry.command?.rule.visibility == .keyOnly {
			item.isHidden = true
			item.allowsKeyEquivalentWhenHidden = true
		}
		return item
	}
}
