// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Which menu of the menu bar holds what.
@MainActor
@Suite("Menu bar layout")
struct MenuBarLayoutTests {
	private func allItems(of menu: NSMenu) -> [NSMenuItem] {
		menu.items.flatMap { item in
			[item] + (item.submenu.map(allItems(of:)) ?? [])
		}
	}

	/** Showing and hiding the sidebars is a View command on macOS. The Window
	 menu is where the system puts commands about windows, not about what is
	 inside one. */
	@Test("The sidebar toggles hang under View")
	func sidebarTogglesLiveInTheViewMenu() throws {
		let mainMenu = MenuGraph.builtMainMenu(for: MenuActionController())
		let view = try #require(mainMenu.item(for: .viewMenu)?.submenu)
		let window = try #require(mainMenu.item(for: .windowMenu)?.submenu)

		for command in [MenuCommand.toggleSidebar, .toggleMemberList] {
			#expect(view.item(for: command) != nil)
			#expect(window.item(for: command) == nil)
		}
	}

	/** The standard editing commands are AppKit's, not this application's.

	 Each carries the selector AppKit's own Edit menu sends and no target, so
	 whatever text view is first responder both validates and performs it. */
	@Test("The Edit menu offers the standard system commands, down the responder chain")
	func editMenuCarriesTheStandardCommands() throws {
		let edit = try #require(MenuGraph.builtMainMenu(for: MenuActionController()).item(for: .editMenu)?.submenu)

		let expected: [String: Selector] = [
			String(localized: .MainWindow.menuEditPasteAndMatchStyle): #selector(NSTextView.pasteAsPlainText(_:)),
			String(localized: .MainWindow.menuEditShowSpellingAndGrammar): #selector(NSText.showGuessPanel(_:)),
			String(localized: .MainWindow.menuEditCheckSpellingWhileTyping): #selector(NSTextView.toggleContinuousSpellChecking(_:)),
			String(localized: .MainWindow.menuEditSmartQuotes): #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)),
			String(localized: .MainWindow.menuEditMakeUpperCase): #selector(NSResponder.uppercaseWord(_:)),
			String(localized: .MainWindow.menuEditStartSpeaking): #selector(NSTextView.startSpeaking(_:)),
		]

		let items = allItems(of: edit)
		for (title, action) in expected {
			let item = try #require(items.first { $0.title == title }, "Missing Edit item: \(title)")
			#expect(item.action == action)
			#expect(item.target == nil, "\(title) must be answered by the first responder")
		}

		/* Shift is in the modifier mask and never in the character. */
		let paste = try #require(items.first { $0.title == String(localized: .MainWindow.menuEditPasteAndMatchStyle) })
		#expect(paste.keyEquivalent == "v")
		#expect(paste.keyEquivalentModifierMask == [.command, .option, .shift])
	}

	/// A menu whose shape follows the selection cannot be learned, so the
	/// Channel and Query menus are installed once and stay installed.
	@Test("The Channel and Query menus are always in the menu bar")
	func channelAndQueryMenusStayInstalled() throws {
		let controller = MenuActionController()
		let mainMenu = try #require(NSApp.mainMenu)

		#expect(mainMenu.item(for: .channelMenu)?.submenu === controller.mainMenuChannelMenu)
		#expect(mainMenu.item(for: .queryMenu)?.submenu === controller.mainMenuDirectMenu)
		#expect(mainMenu.item(for: .channelMenu)?.isHidden == false)
		#expect(mainMenu.item(for: .queryMenu)?.isHidden == false)
	}

	/// The Window menu is the system's: AppKit adds Fill, Center, Move & Resize
	/// and the list of open windows to it.
	@Test("The Window menu is handed to AppKit")
	func windowMenuIsTheSystemWindowsMenu() throws {
		_ = MenuActionController()
		let mainMenu = try #require(NSApp.mainMenu)
		let window = try #require(mainMenu.item(for: .windowMenu)?.submenu)

		#expect(NSApp.windowsMenu === window)
	}
}
