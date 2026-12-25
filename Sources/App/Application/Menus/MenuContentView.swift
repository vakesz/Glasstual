// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

/// The rows a contextual menu was opened on, and the resolver that answers
/// commands against them.
struct MenuTargetContext {
	let resolver: MenuContextResolver
	let context: MenuContextResolver.MenuContext

	init(coordinator: MenuActionController, item: ChatItem?) {
		resolver = coordinator.context
		context = .sidebarItem(item)
	}

	init(coordinator: MenuActionController, members: [Member]) {
		resolver = coordinator.context
		context = .members(members)
	}
}

/// Renders the app's typed command menu graph as native SwiftUI menu content.
/// The `NSMenu` remains the macOS command boundary used by the menu bar and
/// responder chain; no AppKit view is hosted for contextual presentation.
///
/// The menus handed here are the shared AppKit ones, whose validators express
/// availability through `isHidden` as often as through enablement. They are
/// therefore validated once, up front, and snapshotted — the body then only
/// reads that snapshot, so drawing the menu never mutates AppKit state.
struct MenuContentView: View {
	private let entries: [MenuItemSnapshot]
	private let prepareSelection: () -> Void

	var body: some View {
		ForEach(entries) { entry in
			MenuItemView(entry: entry, prepareSelection: prepareSelection)
		}
	}

	fileprivate static func submenu(_ entries: [MenuItemSnapshot], _ prepareSelection: @escaping () -> Void) -> Self {
		Self(entries: entries, prepareSelection: prepareSelection)
	}

	/// The same validated commands for AppKit-owned lists. Each item retains its
	/// action target, so callers may move the items into a larger contextual menu.
	static func nativeMenu(
		menu: NSMenu,
		context: MenuTargetContext? = nil,
		prepareSelection: @escaping () -> Void
	) -> NSMenu {
		MenuItemSnapshot.nativeMenu(
			entries: MenuItemSnapshot.validating(menu, context: context),
			prepareSelection: prepareSelection
		)
	}
}

private struct MenuItemView: View {
	let entry: MenuItemSnapshot
	let prepareSelection: () -> Void

	var body: some View {
		switch entry.content {
		case .separator:
			Divider()
		case let .submenu(children):
			Menu {
				MenuContentView.submenu(children, prepareSelection)
			} label: {
				menuLabel
			}
			.disabled(entry.isEnabled == false)
			.modifier(KeyboardShortcutModifier(shortcut: entry.shortcut))
		case .command where entry.isOn:
			/* A ticked command is a state, and a toggle is how SwiftUI draws
			 one inside a menu. */
			Toggle(isOn: Binding(get: { true }, set: { _ in perform() })) {
				menuLabel
			}
			.disabled(entry.isEnabled == false)
			.modifier(KeyboardShortcutModifier(shortcut: entry.shortcut))
		case .command:
			Button(action: perform) {
				menuLabel
			}
			.disabled(entry.isEnabled == false)
			.modifier(KeyboardShortcutModifier(shortcut: entry.shortcut))
		}
	}

	private func perform() {
		entry.perform(prepareSelection: prepareSelection)
	}

	@ViewBuilder
	private var menuLabel: some View {
		if let symbolName = entry.command?.rule.symbol {
			Label(entry.title, systemImage: symbolName)
		} else {
			Text(entry.title)
		}
	}
}

/// `keyboardShortcut(_:)` takes a shortcut, not an optional one, and applying a
/// placeholder to a command that has none would claim a key the menu bar owns.
private struct KeyboardShortcutModifier: ViewModifier {
	let shortcut: KeyboardShortcut?

	func body(content: Content) -> some View {
		if let shortcut {
			content.keyboardShortcut(shortcut)
		} else {
			content
		}
	}
}
