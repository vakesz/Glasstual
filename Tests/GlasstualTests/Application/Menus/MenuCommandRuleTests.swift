// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// What each command's rule lets it do, given what is in front.
@Suite("Menu command rules")
@MainActor
struct MenuCommandRuleTests {
	private func isAvailable(
		_ command: MenuCommand,
		eligible: Bool = true,
		launched: Bool = true,
		sheet: Bool = false,
		focused: Bool = true,
		hasContext: Bool = false
	) -> Bool {
		MenuItemValidator.isAvailable(
			command: command,
			commandSpecificResult: eligible,
			applicationIsLaunched: launched,
			mainWindowHasAttachedSheet: sheet,
			mainWindowIsFocused: focused,
			hasExplicitMenuContext: hasContext
		)
	}

	private nonisolated static let applicationCommands: [MenuCommand] = [
		.addressBook, .highlightList, .browseTranscriptLogs, .viewLogs, .fileTransfers, .commandPalette,
		.findInAllConversations, .addServer, .importSettings, .exportSettings,
		.appearanceSystem, .appearanceLight, .appearanceDark, .connectToHelpChannel, .connectToTestingChannel,
		.bringAllToFront, .goToConversation, .muteNotifications, .muteNotificationSounds,
	]

	@Test("Every symbol the menus draw exists in the system catalog")
	func symbolNamesResolve() {
		let unavailable = MenuCommand.allCases.compactMap(\.rule.symbol).filter {
			NSImage(systemSymbolName: $0, accessibilityDescription: $0) == nil
		}
		#expect(unavailable.isEmpty, "Unavailable symbols: \(unavailable.sorted())")
	}

	/// A title left dimmed would hide every command beneath it.
	@Test("The titles in the menu bar are the commands ruled as menu titles, and are always enabled")
	func menuTitlesAlwaysValidate() {
		let menu = MenuGraph.builtMainMenu(for: MenuActionController())
		let titles = MenuCommand.allCases.filter { command in command.rule.scope == .menuTitle }

		#expect(Set(menu.items.compactMap(\.command)) == Set(titles))
		for command in titles {
			#expect(isAvailable(command, launched: false, sheet: true, focused: false))
		}
	}

	/// Settings opens without waiting on the rest of launch.
	@Test("Settings, About and Welcome open before launching finishes", arguments: [
		MenuCommand.settings, .about, .welcome,
	])
	func openBeforeLaunchFinishes(command: MenuCommand) {
		#expect(isAvailable(command, launched: false))
	}

	/// They act on the palette itself, repeat a row it has, or are not commands.
	@Test("The command palette leaves out exactly these commands")
	func unsearchableCommands() {
		let unsearchable = Set(MenuCommand.allCases.filter { $0.rule.isSearchable == false })
		#expect(unsearchable == [
			.applicationMenu, .fileMenu, .editMenu, .formatMenu, .viewMenu, .serverMenu, .channelMenu, .queryMenu,
			.navigationMenu, .windowMenu, .helpMenu,
			.paste, .closeWindow, .printLog, .goToConversation, .commandPalette, .increaseFontUnshifted,
		])
	}

	@Test("Application commands run with another window in front, once launched", arguments: applicationCommands)
	func applicationCommandsIgnoreTheFrontWindow(command: MenuCommand) {
		#expect(isAvailable(command, focused: false))
		#expect(isAvailable(command, launched: false, focused: false) == false)
	}

	@Test("Commands about the main window's selection need that window", arguments: [
		MenuCommand.joinChannel, .serverProperties, .markAllRead, .increaseFont, .whois,
	])
	func windowCommandsNeedTheWindow(command: MenuCommand) {
		#expect(isAvailable(command))
		#expect(isAvailable(command, focused: false) == false)
		#expect(isAvailable(command, sheet: true) == false)
	}

	@Test("A sheet blocks only what would use the main window")
	func sheetPolicy() {
		for command in [MenuCommand.addServer, .importSettings, .exportSettings, .goToConversation] {
			#expect(isAvailable(command, sheet: true) == false, "\(command)")
		}
		for command in [MenuCommand.settings, .muteNotifications, .fileTransfers, .browseTranscriptLogs] {
			#expect(isAvailable(command, sheet: true), "\(command)")
		}
	}

	@Test("A clicked context remains usable without focus but never bypasses sheets or eligibility")
	func contextDoesNotBypassSafety() {
		#expect(isAvailable(.joinChannel, focused: false, hasContext: true))
		#expect(isAvailable(.joinChannel, eligible: false, focused: false, hasContext: true) == false)
		#expect(isAvailable(.joinChannel, launched: false, focused: false, hasContext: true) == false)
		#expect(isAvailable(.joinChannel, sheet: true, focused: false, hasContext: true) == false)
	}
}
