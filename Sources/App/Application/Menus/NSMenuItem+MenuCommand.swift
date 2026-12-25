// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension NSMenuItem {
	/// The command this item issues. It is stored in the item's identifier, which
	/// doubles as its accessibility identifier and leaves AppKit's numeric tag to
	/// controls and third-party menu items.
	var command: MenuCommand? {
		get {
			let prefix = AccessibilityIdentifier.menuPrefix
			guard let value = identifier?.rawValue, value.hasPrefix(prefix) else { return nil }
			return MenuCommand(rawValue: String(value.dropFirst(prefix.count)))
		}
		set {
			identifier = newValue.map {
				NSUserInterfaceItemIdentifier(AccessibilityIdentifier.menu($0))
			}
		}
	}
}

extension NSMenu {
	/// The first item that issues `command`, here or in a submenu.
	func item(for command: MenuCommand) -> NSMenuItem? {
		for item in items {
			if item.command == command {
				return item
			}
			if let nested = item.submenu?.item(for: command) {
				return nested
			}
		}
		return nil
	}
}
