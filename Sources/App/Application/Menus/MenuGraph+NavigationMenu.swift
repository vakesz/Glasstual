// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension MenuGraph {
	/// The Go menu.
	static let navigationEntries: [Entry] = [
		.item(String(localized: .MainWindow.menuNavigationServers), .navigationServers, children: [
			.item(
				String(localized: .MainWindow.menuNavigationNextServer),
				.nextServer,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.item(
				String(localized: .MainWindow.menuNavigationPreviousServer),
				.previousServer,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuNavigationNextActiveServer),
				.nextActiveServer,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.item(
				String(localized: .MainWindow.menuNavigationPreviousActiveServer),
				.previousActiveServer,
				#selector(MenuActionController.performNavigationAction(_:))
			),
		]),
		.item(String(localized: .MainWindow.menuNavigationChannels), .navigationChannels, children: [
			.item(
				String(localized: .MainWindow.menuNavigationNextChannel),
				.nextChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.item(
				String(localized: .MainWindow.menuNavigationPreviousChannel),
				.previousChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuNavigationNextActiveChannel),
				.nextActiveChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.item(
				String(localized: .MainWindow.menuNavigationPreviousActiveChannel),
				.previousActiveChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuNavigationNextUnreadChannel),
				.nextUnreadChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
			.item(
				String(localized: .MainWindow.menuNavigationPreviousUnreadChannel),
				.previousUnreadChannel,
				#selector(MenuActionController.performNavigationAction(_:))
			),
		]),
		.separator(),
		.item(
			String(localized: .MainWindow.menuNavigationMoveBackward),
			.moveBackward,
			#selector(MenuActionController.performNavigationAction(_:))
		),
		.item(
			String(localized: .MainWindow.menuNavigationMoveForward),
			.moveForward,
			#selector(MenuActionController.performNavigationAction(_:))
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuNavigationPreviousSelection),
			.previousSelection,
			#selector(MenuActionController.performNavigationAction(_:))
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuNavigationNextHighlight),
			.nextHighlight,
			#selector(MenuActionController.onNextHighlight(_:))
		),
		.item(
			String(localized: .MainWindow.menuNavigationPreviousHighlight),
			.previousHighlight,
			#selector(MenuActionController.onPreviousHighlight(_:))
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuNavigationJumpToCurrentSession),
			.jumpToCurrentSession,
			#selector(MenuActionController.jumpToCurrentSession(_:))
		),
		.item(
			String(localized: .MainWindow.menuNavigationJumpToPresent),
			.jumpToPresent,
			#selector(MenuActionController.jumpToPresent(_:))
		),
		.separator(),
		/* The untitled child is what gives the item a submenu to hand to
			`mainMenuNavigationConversationListMenu`, which is refilled wholesale
			whenever the sidebar changes. */
		.item(String(localized: .MainWindow.menuNavigationChannelList), .navigationChannelList, children: [.item("")]),
		.separator(),
		/* This focuses the sidebar filter field. Channel Search opens a panel of
			its own. */
		.item(
			String(localized: .MainWindow.menuNavigationSearchChannels),
			.searchChannels,
			#selector(MenuActionController.focusSearchField(_:)),
			key: "f",
			modifiers: [.command, .option]
		),
		/* Shift-Command-O, the key Xcode's Open Quickly uses for the same kind
			of type-to-jump panel. Option-Command-D is the system's Dock hiding
			shortcut and never reaches an application. */
		.item(
			String(localized: .MainWindow.menuNavigationChannelSpotlight),
			.channelSpotlight,
			#selector(MenuActionController.showChannelSpotlightWindow(_:)),
			key: "o",
			modifiers: [.command, .shift]
		),
	]
}
