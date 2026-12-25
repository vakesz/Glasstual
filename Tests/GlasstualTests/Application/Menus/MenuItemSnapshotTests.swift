// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import SwiftUI
import Testing

/// What a snapshot keeps of the AppKit menu it was taken from.
@MainActor
@Suite("Menu item snapshots")
struct MenuItemSnapshotTests {
	/// The same menu says as much in SwiftUI as in AppKit.
	@Test("A snapshot carries the item's tick and its key equivalent")
	func snapshotCarriesStateAndShortcut() {
		let menu = NSMenu(title: "Root")
		let ticked = NSMenuItem(title: "Muted", action: nil, keyEquivalent: "m")
		ticked.keyEquivalentModifierMask = [.command, .shift]
		ticked.state = .on
		let plain = NSMenuItem(title: "Plain", action: nil, keyEquivalent: "")
		menu.addItem(ticked)
		menu.addItem(plain)

		let entries = MenuItemSnapshot.validating(menu)

		#expect(entries[0].isOn)
		#expect(entries[0].shortcut == KeyboardShortcut("m", modifiers: [.command, .shift]))
		#expect(entries[1].isOn == false)
		#expect(entries[1].shortcut == nil)
	}

	/// The menus handed to `MenuContentView` are the shared AppKit ones, whose
	/// validators hide mutually exclusive commands instead of disabling them.
	@Test("An item the validator hid is not rendered")
	func hiddenItemsAreDropped() {
		let validator = RecordingMenuValidator()
		validator.hiddenTitles = ["Disconnect"]

		let entries = MenuItemSnapshot.validating(validator.menu(["Connect", "Disconnect"]))

		#expect(entries.map(\.title) == ["Connect"])
	}

	/// A context menu leaves out what does not apply rather than dimming it.
	@Test("An item the validator disabled is left out of the context menu")
	func enablementComesFromValidation() {
		let validator = RecordingMenuValidator()
		validator.disabledTitles = ["Kick"]

		let entries = MenuItemSnapshot.validating(validator.menu(["Ban", "Kick"]))

		#expect(entries.map(\.title) == ["Ban"])
		#expect(entries.first?.isEnabled == true)
	}

	@Test("Separators left with nothing to separate are dropped")
	func redundantSeparatorsAreDropped() {
		let validator = RecordingMenuValidator()
		validator.disabledTitles = ["Kick"]
		let source = validator.menu(["Ban", "Kick"])
		source.insertItem(.separator(), at: 1)
		source.addItem(.separator())

		let entries = MenuItemSnapshot.validating(source)

		#expect(entries.map(\.title) == ["Ban"])
	}

	/// Validation rewrites titles, hidden flags and submenus, so it stays out of
	/// a view's `body`.
	@Test("The menu is validated once, before the content is described")
	func validationRunsOnceOutsideTheViewBody() {
		let validator = RecordingMenuValidator()
		let menu = validator.menu(["Ban", "Kick"])

		let entries = MenuItemSnapshot.validating(menu)
		let afterFirstPass = validator.validationCount

		#expect(entries.count == 2)
		#expect(afterFirstPass == 2)

		/* Reading the snapshot again asks AppKit nothing. */
		#expect(entries.map(\.isEnabled) == [true, true])
		#expect(validator.validationCount == afterFirstPass)
	}

	@Test("Separators and submenus keep their shape")
	func separatorsAndSubmenusAreDescribed() throws {
		let validator = RecordingMenuValidator()
		let parent = validator.menu(["Client-to-Client"])
		parent.addItem(.separator())
		parent.item(at: 0)?.submenu = validator.menu(["Lag (PING)"])
		let trailing = try #require(validator.menu(["Kick"]).items.first)
		trailing.menu?.removeItem(trailing)
		parent.addItem(trailing)

		let entries = MenuItemSnapshot.validating(parent)

		#expect(entries.count == 3)
		guard case let .submenu(children) = entries[0].content else {
			Issue.record("The first entry should carry a submenu")
			return
		}
		#expect(children.map(\.title) == ["Lag (PING)"])
		guard case .separator = entries[1].content else {
			Issue.record("The second entry should be a separator")
			return
		}
	}

	@Test("A hidden item inside a submenu is dropped too")
	func hiddenSubmenuItemsAreDropped() {
		let validator = RecordingMenuValidator()
		validator.hiddenTitles = ["Take Operator Status"]

		let parent = validator.menu(["Modes"])
		parent.item(at: 0)?.submenu = validator.menu(["Give Operator Status", "Take Operator Status"])

		let entries = MenuItemSnapshot.validating(parent)

		guard case let .submenu(children) = entries[0].content else {
			Issue.record("The entry should carry a submenu")
			return
		}
		#expect(children.map(\.title) == ["Give Operator Status"])
	}

	@Test("A submenu left with nothing in it is dropped with its separator")
	func emptySubmenusAreDropped() {
		let validator = RecordingMenuValidator()
		validator.disabledTitles = ["All Messages"]
		let parent = validator.menu(["Notifications", "Close"])
		parent.item(at: 0)?.submenu = validator.menu(["All Messages"])
		parent.insertItem(.separator(), at: 1)

		#expect(MenuItemSnapshot.validating(parent).map(\.title) == ["Close"])
	}
}
