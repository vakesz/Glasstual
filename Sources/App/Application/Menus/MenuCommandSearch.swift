// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** The menu bar's commands, as the command palette lists and runs them.

 Titles, ticks, keys and actions are read from the menu items themselves, so a
 command added to a menu appears here without being named again. Only items this
 application's menu controller answers qualify: what AppKit and Services add to
 the menus carries no ``MenuCommand``.

 The palette holds the keyboard while it is open, so no command would find the
 main window in front. Every question is therefore asked about that window's
 selected row explicitly, the way a contextual menu asks about the row it was
 opened on. */
@MainActor
struct MenuCommandSearch {
	private struct Candidate {
		let item: NSMenuItem
		let command: MenuCommand
		/// The titles of the menus the item hangs in, outermost first.
		let path: [String]
	}

	let controller: MenuActionController
	var menu = NSApp.mainMenu

	/// The commands the menu bar shows now, in its order. A command several menus
	/// offer is listed once, where it is first.
	func entries() -> [CommandPaletteEntry] {
		withSelectedRow {
			var listed: Set<MenuCommand> = []
			return candidates().compactMap { candidate in
				guard listed.contains(candidate.command) == false else { return nil }
				let isEnabled = controller.validateMenuItem(candidate.item)
				/* The validator hides the state of a paired command that does not
				 apply, such as Disconnect while disconnected. */
				guard candidate.item.isHidden == false else { return nil }
				listed.insert(candidate.command)
				return entry(for: candidate, isEnabled: isEnabled)
			}
		}
	}

	/** Runs `command` as its menu item would, with the confirmations it asks.

	 The selection can change after the command was listed, so its item is
	 validated again. Returns whether the command was sent. */
	@discardableResult
	func perform(_ command: MenuCommand) -> Bool {
		withSelectedRow {
			guard let item = candidates().first(where: { $0.command == command })?.item, let action = item.action,
			      controller.validateMenuItem(item), item.isHidden == false
			else { return false }
			if command.rule.scope == .mainWindow {
				ApplicationForeground.bringForward(controller.mainWindow)
			}
			return NSApp.sendAction(action, to: item.target, from: item)
		}
	}

	private func withSelectedRow<Result>(_ body: () -> Result) -> Result {
		controller.context.withContext(.sidebarItem(controller.mainWindow.selectedItem), perform: body)
	}

	private func candidates() -> [Candidate] {
		menu.map { candidates(in: $0, path: []) } ?? []
	}

	private func candidates(in menu: NSMenu, path: [String]) -> [Candidate] {
		menu.items.flatMap { item -> [Candidate] in
			if let submenu = item.submenu {
				return candidates(in: submenu, path: path + [item.title])
			}
			guard let command = item.command, command.rule.isSearchable, item.target === controller else { return [] }
			return [Candidate(item: item, command: command, path: path)]
		}
	}

	private func entry(for candidate: Candidate, isEnabled: Bool) -> CommandPaletteEntry {
		CommandPaletteEntry(
			action: .menuCommand(candidate.command),
			title: candidate.item.title,
			detail: candidate.path.dropFirst().reduce(candidate.path.first) { path, title in
				path.map { String(localized: .CommandPalette.menuPath($0, title)) }
			},
			symbolName: candidate.command.rule.symbol ?? "filemenu.and.selection",
			searchTerms: [candidate.item.title] + candidate.path,
			shortcut: Self.shortcut(of: candidate.item),
			isOn: candidate.item.state == .on,
			isEnabled: isEnabled
		)
	}

	/// The item's key equivalent, with its modifiers in the order a menu draws
	/// them.
	private static func shortcut(of item: NSMenuItem) -> String? {
		guard item.keyEquivalent.isEmpty == false else { return nil }
		let glyphs: [(NSEvent.ModifierFlags, String)] = [
			(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
		]
		let modifiers = glyphs.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
		return modifiers + item.keyEquivalent.uppercased()
	}
}
