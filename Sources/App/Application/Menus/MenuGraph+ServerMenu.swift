// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension MenuGraph {
	static let serverEntries: [Entry] = [
		.item(String(localized: .MainWindow.menuServerConnect), .connect, #selector(MenuActionController.connect(_:))),
		/* Option reveals the proxy-free variant in place, which is how macOS
			offers a modified form of the command above it. AppKit swaps in an
			alternate whose modifiers differ from the primary's, and Connect has
			none. Option alone therefore has to be the whole mask, or the swap
			waits for Command as well. */
		.item(
			String(localized: .MainWindow.menuServerConnectWithoutProxy),
			.connectWithoutProxy,
			#selector(MenuActionController.connectBypassingProxy(_:)),
			modifiers: .option,
			isAlternate: true
		),
		.item(String(localized: .MainWindow.menuServerDisconnect), .disconnect, #selector(MenuActionController.disconnect(_:))),
		.item(
			String(localized: .MainWindow.menuServerCancelReconnect),
			.cancelReconnect,
			#selector(MenuActionController.cancelReconnection(_:))
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuServerChannelList),
			.channelList,
			#selector(MenuActionController.showServerChannelList(_:))
		),
		.item(
			String(localized: .MainWindow.menuServerChangeNickname),
			.changeNickname,
			#selector(MenuActionController.showServerChangeNicknameSheet(_:))
		),
		.item(
			String(localized: .MainWindow.menuServerSignInAgain),
			.signInAgainWithSASL,
			#selector(MenuActionController.showSASLSignInSheet(_:))
		),
		.item(
			String(localized: .MainWindow.menuServerRegisterAccount),
			.registerAccount,
			#selector(MenuActionController.showRegisterAccountSheet(_:))
		),
		.separator(),
		/* Add Server… is in the File menu and the toolbar: it makes a server
			rather than acting on the selected one. */
		.item(
			String(localized: .MainWindow.menuServerDuplicateServer),
			.duplicateServer,
			#selector(MenuActionController.duplicateServer(_:))
		),
		.item(String(localized: .MainWindow.menuServerDeleteServer), .deleteServer, #selector(MenuActionController.deleteServer(_:))),
		.separator(),
		.item(
			String(localized: .MainWindow.menuServerAddChannel),
			.addChannel,
			#selector(MenuActionController.addChannel(_:))
		),
		.separator(),
		/* The comma key names "the settings of", so the three scopes read as
			one family: ⌘, for the application, ⇧⌘, for the server, ⌥⌘, for the
			channel. */
		.item(
			String(localized: .MainWindow.menuServerProperties),
			.serverProperties,
			#selector(MenuActionController.showServerPropertiesSheet(_:)),
			key: ",",
			modifiers: [.command, .shift]
		),
	]
}
