// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Conversation notifications menu")
struct MenuConversationNotificationsTests {
	private static let commands: [MenuCommand] = [
		.notifyAllMessages, .notifyMentionsOnly, .muteForOneHour, .muteForEightHours,
		.muteUntilTomorrow, .muteUntilTurnedOff, .unmuteConversation,
	]

	private struct Fixture {
		let controller = MenuActionController()
		let session = TestServerSession()
		let conversation: Conversation

		init(_ name: String = "#chat", isDirect: Bool = false, isConsole: Bool = false) throws {
			conversation = try #require(isConsole
				? session.findConversationOrCreate(name, isConsole: true)
				: session.findConversationOrCreate(name, isDirect: isDirect))
			controller.context.pointedSession = session
			controller.context.pointedConversation = conversation
		}

		func item(_ command: MenuCommand) throws -> NSMenuItem {
			try #require(controller.mainMenuChannelMenu.item(for: command))
		}

		func ticked() throws -> [MenuCommand] {
			try MenuConversationNotificationsTests.commands.filter {
				let item = try item($0)
				_ = controller.validator.validateCommand(item)
				return item.state == .on
			}
		}
	}

	@Test("The channel and the direct conversation menu both hold every item")
	func bothMenusHoldTheItems() throws {
		let controller = MenuActionController()
		for menu in [controller.mainMenuChannelMenu, controller.mainMenuDirectMenu] {
			let submenu = try #require(menu.item(for: .conversationNotifications)?.submenu)
			#expect(submenu.items.compactMap(\.command) == Self.commands)
		}
	}

	@Test("Choosing a level ticks it and keeps the mute")
	func levels() throws {
		let fixture = try Fixture()
		#expect(try fixture.ticked() == [.notifyMentionsOnly])
		try fixture.controller.changeConversationNotifications(fixture.item(.muteUntilTurnedOff))
		try fixture.controller.changeConversationNotifications(fixture.item(.notifyAllMessages))

		#expect(try fixture.ticked() == [.notifyAllMessages, .muteUntilTurnedOff])
		#expect(fixture.conversation.config.notifications
			== ConversationNotifications(level: .allMessages, mute: .untilTurnedOff))
	}

	@Test("Unmute is offered only while muted, and names the end of a timed mute")
	func unmute() throws {
		let fixture = try Fixture("friend", isDirect: true)
		let unmute = try fixture.item(.unmuteConversation)
		#expect(fixture.controller.validator.validateCommand(unmute) == false)

		try fixture.controller.changeConversationNotifications(fixture.item(.muteForOneHour))
		let end = try #require(fixture.conversation.config.mutedUntil)
		#expect(abs(end.timeIntervalSinceNow - 3600) < 60)
		#expect(fixture.controller.validator.validateCommand(unmute))
		#expect(unmute.title == String(localized: .MainWindow.menuNotificationsUnmuteEnding(DateFormatting.upcoming(end))))

		try fixture.controller.changeConversationNotifications(fixture.item(.muteUntilTurnedOff))
		#expect(fixture.controller.validator.validateCommand(unmute))
		#expect(unmute.title == String(localized: .MainWindow.menuNotificationsUnmute))

		fixture.controller.changeConversationNotifications(unmute)
		#expect(fixture.conversation.config.notifications.mute == .off)
	}

	@Test("A console has nothing to choose")
	func console() throws {
		let fixture = try Fixture("Server Traffic", isConsole: true)
		for command in Self.commands {
			#expect(try fixture.controller.validator.validateCommand(fixture.item(command)) == false, "\(command)")
		}
	}
}
