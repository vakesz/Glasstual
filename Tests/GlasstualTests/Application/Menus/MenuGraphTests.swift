// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation
@testable import Glasstual
import Testing

/// What every item the factory builds carries: a title from the catalog, an
/// action something answers, and a shortcut of its own.
@MainActor
@Suite("Menu graph items")
struct MenuGraphTests {
	nonisolated struct Shortcut: Sendable {
		let command: MenuCommand
		let key: String
		var modifiers: NSEvent.ModifierFlags = .command
	}

	/// English values from a feature that contributes menu commands.
	private static func catalogValues(feature: String) throws -> Set<String> {
		let url = RepositoryPaths.appSources.appending(path: "Features/\(feature)/\(feature).xcstrings")
		let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
		let strings = catalog?["strings"] as? [String: Any] ?? [:]

		var values: Set<String> = []
		for entry in strings.values {
			guard let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any],
			      let english = localizations["en"] as? [String: Any],
			      let unit = english["stringUnit"] as? [String: Any],
			      let value = unit["value"] as? String
			else { continue }
			values.insert(value)
		}
		return values
	}

	/** Every item the factory built, separators aside.

	 The graph is built uninstalled: macOS adds its own items (Writing Tools,
	 AutoFill, Emoji & Symbols, Start Dictation) to `NSApp.mainMenu` as soon as
	 it is installed, and those are the system's to translate. */
	private func factoryItems(of menu: NSMenu) -> [NSMenuItem] {
		menu.items.flatMap { item -> [NSMenuItem] in
			let nested = item.submenu.map(factoryItems(of:)) ?? []
			guard item.isSeparatorItem == false else { return nested }
			return [item] + nested
		}
	}

	private func everyMenu(of controller: MenuActionController) -> [NSMenu] {
		[
			MenuGraph.builtMainMenu(for: controller),
			controller.transcriptChannelNameMenu,
			controller.transcriptGeneralMenu,
			controller.transcriptURLMenu,
			controller.dockMenu,
			controller.mainMenuChannelMenu,
			controller.mainMenuDirectMenu,
			controller.sidebarNoSelectionMenu,
			controller.userControlMenu,
		]
	}

	@Test("Every title the menu graph draws comes from the String Catalog")
	func everyMenuTitleIsLocalized() throws {
		let values = try Self.catalogValues(feature: "MainWindow")
			.union(Self.catalogValues(feature: "Sidebar"))
			.union(Self.catalogValues(feature: "TranscriptLogViewer"))
			.union(Self.catalogValues(feature: "ScrollbackSearch"))

		let unlocalized = everyMenu(of: MenuActionController())
			.flatMap(factoryItems(of:))
			/* Two items are deliberately untitled: the placeholders that give
			 Navigation ▸ Conversation List and Format submenus to hand to the
			 sidebar and to the window's formatter, both of which replace them wholesale
			 before anyone reads them. An empty title is not an untranslated
			 one. */
			.filter { $0.title.isEmpty == false }
			/* The transcript's Search item names whichever service the system
			 is set to use, dropped into `search-provider-menu-title` in
			 the Application catalog rather than held whole in this one. */
			.filter { $0.command != .webSearch }
			.map(\.title)
			.filter { values.contains($0) == false }

		#expect(unlocalized.isEmpty, "Untranslatable menu titles: \(Set(unlocalized).sorted())")
	}

	@Test("Menu-bar commands answer the shortcuts the platform and its apps use for them", arguments: [
		/* Control-Command-S shows and hides the sidebar in Finder, Mail, Notes
		 and Freeform; Option-Command-I is the system's inspector shortcut, and
		 the member list is one. */
		Shortcut(command: .toggleSidebar, key: "s", modifiers: [.command, .control]),
		Shortcut(command: .toggleMemberList, key: "i", modifiers: [.command, .option]),
		Shortcut(command: .searchChannels, key: "f", modifiers: [.command, .option]),
		/* Command-F stays the open transcript's find bar; the search across
			every conversation is the shifted one. */
		Shortcut(command: .findText, key: "f"),
		Shortcut(command: .findInAllConversations, key: "f", modifiers: [.command, .shift]),
		Shortcut(command: .useSelectionForFind, key: "e"),
		Shortcut(command: .channelSpotlight, key: "o", modifiers: [.command, .shift]),
		Shortcut(command: .mainWindow, key: "1"),
		Shortcut(command: .addressBook, key: "2"),
		Shortcut(command: .highlightList, key: "3"),
		Shortcut(command: .browseTranscriptLogs, key: "4"),
		Shortcut(command: .fileTransfers, key: "l", modifiers: [.command, .option]),
		Shortcut(command: .increaseFont, key: "+"),
		Shortcut(command: .increaseFontUnshifted, key: "="),
		Shortcut(command: .decreaseFont, key: "-"),
		Shortcut(command: .actualSize, key: "0"),
	])
	func shortcuts(_ shortcut: Shortcut) throws {
		let item = try #require(MenuGraph.builtMainMenu(for: MenuActionController()).item(for: shortcut.command))

		#expect(item.keyEquivalent == shortcut.key)
		#expect(item.keyEquivalentModifierMask == shortcut.modifiers)
	}

	/// Command-= is the plus key of a US keyboard pressed without Shift. Its
	/// item is there for the key alone, so it stays hidden once validated.
	@Test("The second zoom key is a hidden item that still answers its key")
	func unshiftedZoomItemStaysHidden() throws {
		let menu = MenuGraph.builtMainMenu(for: MenuActionController())
		let item = try #require(menu.item(for: .increaseFontUnshifted))

		#expect(item.isHidden)
		#expect(item.allowsKeyEquivalentWhenHidden)
		#expect(item.action == menu.item(for: .increaseFont)?.action)
		MenuContextualVisibility.settle(item, isAvailable: true, isContextual: false)
		#expect(item.isHidden)
	}

	@Test("Add Channel leaves the zoom keys alone")
	func addChannelHasNoShortcut() throws {
		let controller = MenuActionController()
		let item = try #require(controller.mainMenuChannelMenu.item(for: .addChannel))

		#expect(item.keyEquivalent.isEmpty)
	}

	/** Formatting is a menu of its own, with the shortcuts every macOS text
	 editor uses. */
	@Test("The Format menu carries the three standard text shortcuts")
	func formatMenuCarriesTheStandardShortcuts() throws {
		let controller = MenuActionController()
		let mainMenu = try #require(NSApp.mainMenu)
		let format = try #require(mainMenu.item(for: .formatMenu))
		#expect(format.title == String(localized: .MainWindow.menuBarFormat))

		/* The window's formatter fills the submenu in; before that it is the
		 placeholder the factory leaves behind. */
		let formatter = TextFormattingMenu()
		let menu = try #require(formatter.makeMenu())
		controller.mainMenuFormatMenuItem?.submenu = menu

		let expected: [(TextFormatterCommand, String)] = [(.bold, "b"), (.italics, "i"), (.underline, "u")]
		for (command, key) in expected {
			let item = try #require(menu.items.first { $0.tag == command.rawValue })
			#expect(item.keyEquivalent == key)
			#expect(item.keyEquivalentModifierMask == .command)
		}

		/* The same menu, so the input field's context menu offers the same
		 commands with the same shortcuts. */
		let contextMenu = try #require(formatter.formatterMenu.submenu)
		#expect(contextMenu.items.map(\.tag) == menu.items.map(\.tag))
	}

	/// Every action has to resolve on the object the factory targeted.
	@Test("Every menu action resolves on the object the item targets")
	func everyMenuActionResolves() {
		/* A responder-chain item carries no target, so there is no one object to
		 ask, but the selector still has to exist somewhere. Between them these
		 three answer every standard editing, window and application command the
		 graph sends: `undo:` and `redo:` are `NSWindow`'s, the text commands are
		 `NSTextView`'s, and `arrangeInFront:` is the application's. */
		let responderClasses: [AnyClass] = [NSTextView.self, NSWindow.self, NSApplication.self]
		let controller = MenuActionController()

		for item in everyMenu(of: controller).flatMap(factoryItems(of:)) {
			// An item with a submenu carries AppKit's own submenuAction:.
			guard item.hasSubmenu == false, let action = item.action else { continue }
			guard let target = item.target else {
				#expect(
					responderClasses.contains { $0.instancesRespond(to: action) },
					"\(item.title) sends \(action) down the responder chain, and nothing answers it"
				)
				continue
			}
			#expect(
				(target as AnyObject).responds(to: action),
				"\(item.title) sends \(action) to an object that does not answer it"
			)
		}
	}

	/// AppKit swaps in an alternate whose modifiers differ from the primary's.
	/// Connect has none, so its alternate waits for Option alone.
	@Test("Option alone reveals Connect Without Proxy in place of Connect")
	func connectWithoutProxyIsTheOptionAlternate() throws {
		let mainMenu = MenuGraph.builtMainMenu(for: MenuActionController())
		let connect = try #require(mainMenu.item(for: .connect))
		let withoutProxy = try #require(mainMenu.item(for: .connectWithoutProxy))

		#expect(withoutProxy.isAlternate)
		#expect(withoutProxy.keyEquivalent == connect.keyEquivalent)
		#expect(connect.keyEquivalentModifierMask.isEmpty)
		#expect(withoutProxy.keyEquivalentModifierMask == .option)
	}

	/// Two commands on one shortcut leave AppKit to pick one of them.
	@Test("No two menu-bar commands share a shortcut")
	func menuBarShortcutsAreUnique() throws {
		let controller = MenuActionController()
		let formatMenu = try #require(TextFormattingMenu().makeMenu())
		let menus = [
			MenuGraph.builtMainMenu(for: controller),
			controller.mainMenuChannelMenu,
			controller.mainMenuDirectMenu,
			formatMenu,
		]

		var owners: [String: [String]] = [:]
		for item in menus.flatMap(factoryItems(of:))
			where item.keyEquivalent.isEmpty == false && item.isAlternate == false
		{
			let modifiers = item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask)
			owners["\(modifiers.rawValue) \(item.keyEquivalent.lowercased())", default: []].append(item.title)
		}

		let shared = owners.values.filter { $0.count > 1 }
		#expect(shared.isEmpty, "Shortcuts with more than one command: \(shared)")
	}
}
