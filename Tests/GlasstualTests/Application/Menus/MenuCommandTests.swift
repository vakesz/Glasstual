// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("Menu command vocabulary")
@MainActor
struct MenuCommandTests {
	/** A command offered in two menus is one command, with one identity
	 reachable from both. */
	@Test("The same command is offered from both of its menus")
	func placementDoesNotForkIdentity() {
		let controller = MenuActionController()
		let mainMenu = MenuGraph.builtMainMenu(for: controller)

		for command in [MenuCommand.changeNickname, .copy, .paste, .queryLogs] {
			#expect(controller.transcriptGeneralMenu.item(for: command) != nil, "\(command) is missing from the transcript menu")
		}
		#expect(mainMenu.item(for: .changeNickname) != nil)
		#expect(mainMenu.item(for: .copy) != nil)
		#expect(controller.mainMenuDirectMenu.item(for: .queryLogs) != nil)
		#expect(controller.sidebarNoSelectionMenu.item(for: .addServer) != nil)
		#expect(controller.dockMenu.item(for: .muteNotifications) != nil)
		#expect(controller.dockMenu.item(for: .muteNotificationSounds) != nil)
	}

	@Test(
		"The main window answers while it is main, or in the background while it is the window that comes forward",
		arguments: [
			(true, true, true, true),
			(false, true, true, false),
			(false, false, true, true),
			(false, false, false, false),
			(true, false, false, false),
		]
	)
	func mainWindowAnswersInTheBackground(
		isMainWindow: Bool, applicationIsActive: Bool, isFrontmostWindow: Bool, expected: Bool
	) {
		#expect(MenuItemValidator.mainWindowAnswers(
			isMainWindow: isMainWindow, applicationIsActive: applicationIsActive, isFrontmostWindow: isFrontmostWindow
		) == expected)
	}

	@Test("A failed command-specific check is never overridden by the policy")
	func commandSpecificFailureWins() {
		#expect(
			MenuItemValidator.isAvailable(
				command: .about,
				commandSpecificResult: false,
				applicationIsLaunched: true,
				mainWindowHasAttachedSheet: false,
				mainWindowIsFocused: true,
				hasExplicitMenuContext: false
			) == false
		)
	}

	/// A switch names what the next press does, not the state it is in.
	@Test("The member list title follows the pane's state")
	func memberListTitleFollowsState() {
		let shown = MenuCommand.memberListTitle(isVisible: true)
		let hidden = MenuCommand.memberListTitle(isVisible: false)

		#expect(shown != hidden)
		#expect(shown.isEmpty == false)
		#expect(hidden.isEmpty == false)
	}
}
