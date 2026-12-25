// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// Which menu commands the command palette lists, and when it may run one. The
/// window is never the main window here, as it never is while the palette has
/// the keyboard.
@MainActor
@Suite("Menu command search")
struct MenuCommandSearchTests {
	private func withSelectedChannel(
		_ body: (MenuCommandSearch, MainWindow, TestServerSession, Conversation) throws -> Void
	) async throws {
		try await MenuContentViewTests().withChannelMenu { controller, window, session, _ in
			let channel = try #require(session.findConversationOrCreate("#palette"))
			window.select(channel)
			try #require(window.selectedConversation === channel)
			try #require(window.isMainWindow == false)
			try body(MenuCommandSearch(controller: controller), window, session, channel)
		}
	}

	private func entry(_ command: MenuCommand, in search: MenuCommandSearch) -> CommandPaletteEntry? {
		search.entries().first { $0.action == .menuCommand(command) }
	}

	@Test("Only commands of the application's own menus that may be searched are listed, once each")
	func listsSearchableCommands() async throws {
		try await withSelectedChannel { search, _, _, _ in
			let commands = search.entries().compactMap { entry -> MenuCommand? in
				guard case let .menuCommand(command) = entry.action else { return nil }
				return command
			}
			#expect(Set(commands).count == commands.count)
			let unsearchable = commands.filter { $0.rule.isSearchable == false }
			#expect(unsearchable.isEmpty)
			#expect(Set(commands).isSuperset(of: [.settings, .addressBook, .modifyTopic, .findText, .appearanceDark, .addChannel]))
			#expect(Set(commands).isDisjoint(with: [
				.quit, .cut, .copy, .paste, .minimize, .closeWindow, .commandPalette, .goToConversation, .kick, .whois,
			]))
		}
	}

	@Test("A private conversation lists its logs once")
	func listsLogsOnce() async throws {
		try await withSelectedChannel { search, window, session, _ in
			let conversation = try #require(session.findConversationOrCreate("alice", as: .direct))
			window.select(conversation)
			try #require(window.selectedConversation === conversation)
			let title = String(localized: .MainWindow.menuQueryLogs)
			#expect(search.entries().filter { $0.title == title }.map(\.action) == [.menuCommand(.viewConversationLogs)])
		}
	}

	@Test("A row names its menus and keeps the item's keys and tick")
	func describesTheMenuItem() async throws {
		try await withSelectedChannel { search, _, _, _ in
			let topic = try #require(entry(.modifyTopic, in: search))
			#expect(topic.detail == String(localized: .MainWindow.menuBarChannel))
			#expect(topic.shortcut == "⌘T")
			#expect(entry(.findInAllConversations, in: search)?.shortcut == "⇧⌘F")

			let dark = try #require(entry(.appearanceDark, in: search))
			#expect(dark.detail == "View ▸ Appearance")
			#expect(dark.shortcut == nil)
			let appearances = [MenuCommand.appearanceSystem, .appearanceLight, .appearanceDark]
			let ticked = appearances.compactMap { entry($0, in: search) }.filter(\.isOn)
			#expect(ticked.count == 1)
		}
	}

	@Test("An unavailable command stays, and only the current one of a pair is listed")
	func keepsUnavailableCommands() async throws {
		try await withSelectedChannel { search, _, session, channel in
			#expect(entry(.modifyTopic, in: search)?.isEnabled == false)
			#expect(entry(.connect, in: search) != nil)
			#expect(entry(.disconnect, in: search) == nil)
			#expect(entry(.joinChannel, in: search) != nil)
			#expect(entry(.leaveChannel, in: search) == nil)

			session.markAsLoggedIn()
			channel.activate()
			#expect(entry(.joinChannel, in: search) == nil)
			#expect(entry(.leaveChannel, in: search)?.isEnabled == true)
		}
	}

	@Test("A command about the selected row is available while another window has the keyboard")
	func answersForTheSelectedRow() async throws {
		try await withSelectedChannel { search, window, _, channel in
			#expect(entry(.toggleFavorite, in: search)?.isEnabled == true)
			#expect(search.perform(.toggleFavorite))
			#expect(channel.config.isFavorite)
			#expect(window.selectedConversation === channel)
		}
	}

	@Test("A command that became unavailable after it was listed is refused")
	func refusesWhatBecameUnavailable() async throws {
		try await withSelectedChannel { search, window, session, channel in
			#expect(entry(.toggleFavorite, in: search)?.isEnabled == true)
			window.select(session)
			try #require(window.selectedItem === session)
			#expect(search.perform(.toggleFavorite) == false)
			#expect(channel.config.isFavorite == false)
		}
	}

	@Test("A command that is no longer the current one of its pair is refused")
	func refusesTheHiddenOneOfAPair() async throws {
		try await withSelectedChannel { search, _, _, _ in
			#expect(search.perform(.disconnect) == false)
			#expect(search.perform(.leaveChannel) == false)
		}
	}

	@Test("A command the palette does not list cannot be run through it")
	func refusesUnsearchableCommands() async throws {
		try await withSelectedChannel { search, _, _, _ in
			#expect(search.perform(.closeWindow) == false)
			#expect(search.perform(.quit) == false)
		}
	}

	/// The confirmation belongs to the menu item's action, so the palette has to
	/// send that action and none of its own.
	@Test("A destructive command sends the action of its menu item")
	func sendsTheItemsOwnAction() async throws {
		try await withSelectedChannel { search, _, session, channel in
			let item = try #require(search.menu?.item(for: .deleteChannel))
			#expect(item.action == #selector(MenuActionController.deleteConversation(_:)))
			item.action = #selector(MenuActionController.toggleFavorite(_:))
			#expect(search.perform(.deleteChannel))
			#expect(channel.config.isFavorite)
			#expect(session.conversationList.contains { $0 === channel })
		}
	}
}
