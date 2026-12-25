// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Menu presentation")
struct MenuPresentationTests {
	@Test("An item with no symbol is left without an image, submenus included")
	func symbolPassLeavesUnmappedItemsPlain() {
		let menu = NSMenu(title: "Root")
		let symbolItem = NSMenuItem(title: "Connect", action: nil, keyEquivalent: "")
		symbolItem.command = .connect
		let plainItem = NSMenuItem(title: "Nested", action: nil, keyEquivalent: "")
		let submenu = NSMenu(title: "Nested")
		let nestedSymbol = NSMenuItem(title: "Get Info", action: nil, keyEquivalent: "")
		nestedSymbol.command = .whois
		let nestedPlain = NSMenuItem(title: "Plain", action: nil, keyEquivalent: "")

		submenu.addItem(nestedSymbol)
		submenu.addItem(nestedPlain)
		plainItem.submenu = submenu
		menu.addItem(symbolItem)
		menu.addItem(plainItem)

		MenuPresentation.apply(to: menu)

		#expect(symbolItem.image != nil)
		#expect(plainItem.image == nil)
		#expect(nestedSymbol.image != nil)
		#expect(nestedPlain.image == nil)
	}

	@Test("A reply menu carries the responder selectors and the message it was built for")
	func replyMenuRetainsResponderSelectorsAndContext() throws {
		let target = MenuTarget()
		let items = MenuPresentation.messageReplyItems(
			messageIdentifier: "message-42",
			nickname: "alice",
			excerpt: "Hello",
			target: target
		)

		#expect(items.count == 3)
		#expect(items[0].isSeparatorItem)
		#expect(items[1].action == #selector(MenuTarget.replyToMessage(_:)))
		#expect(items[1].target === target)
		#expect((items[1].representedObject as? MessageMenuContext)?.messageIdentifier == "message-42")

		let reactionItems = try #require(items[2].submenu).items

		/* The same row the reaction popover offers, then Other…. */
		let row = RecentReactions.row(recent: SettingsKeys.Reactions.recent.value)
		#expect(reactionItems.count == row.count + 2)
		#expect(reactionItems[0].action == #selector(MenuTarget.reactToMessage(_:)))
		#expect(reactionItems.prefix(row.count).map { ($0.representedObject as? MessageMenuContext)?.emoji } == row)
		#expect(reactionItems.last?.action == #selector(MenuTarget.reactToMessageWithOtherEmoji(_:)))
	}

	@Test("The React menu checks the reader's own reactions and offers to take them back")
	func reactMenuWithdrawsOwnReactions() throws {
		let row = RecentReactions.row(recent: SettingsKeys.Reactions.recent.value)
		let common = try #require(row.first)
		let items = try #require(MenuPresentation.messageReplyItems(
			messageIdentifier: "message-42",
			nickname: "alice",
			excerpt: "Hello",
			ownReactions: ["\u{1F9CA}", common],
			target: MenuTarget()
		).last?.submenu).items

		let own = items.filter { $0.state == .on }
		#expect(own.map(\.title) == ["\u{1F9CA}", common])
		#expect(own.allSatisfy { $0.action == #selector(MenuActionController.withdrawReactionFromMessage(_:)) })
		#expect(items.count == row.count + 3)
	}

	@Test("A share menu with nothing to share is present but disabled")
	func emptyShareMenuItemKeepsMenuShape() {
		let item = MenuPresentation.shareMenuItem(for: [])

		#expect(item.isEnabled == false)
		#expect(item.image != nil)
	}
}

@MainActor
private final class MenuTarget: NSObject {
	@objc func replyToMessage(_: Any?) {}
	@objc func reactToMessage(_: Any?) {}
	@objc func reactToMessageWithOtherEmoji(_: Any?) {}
}
