// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// A validator that expresses availability the way the application's own menu
/// validators do, by hiding the item or by disabling it, and records what ran.
@MainActor
final class RecordingMenuValidator: NSObject, NSMenuItemValidation {
	var hiddenTitles: Set<String> = []
	var disabledTitles: Set<String> = []
	private(set) var validationCount = 0
	private(set) var invokedItems: [NSMenuItem] = []

	@objc
	func invoke(_ sender: Any?) {
		if let item = sender as? NSMenuItem {
			invokedItems.append(item)
		}
	}

	func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
		validationCount += 1
		menuItem.isHidden = hiddenTitles.contains(menuItem.title)
		return disabledTitles.contains(menuItem.title) == false
	}

	/// A menu of items this validates and answers.
	func menu(_ titles: [String]) -> NSMenu {
		let menu = NSMenu(title: "")
		for title in titles {
			let item = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
			item.target = self
			menu.addItem(item)
		}
		return menu
	}
}
