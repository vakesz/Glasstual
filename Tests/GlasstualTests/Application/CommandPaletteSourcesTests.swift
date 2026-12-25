// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// What choosing a palette row does to the running application.
@MainActor
@Suite("Command palette sources")
struct CommandPaletteSourcesTests {
	private func withSelectedChannel(
		_ body: (CommandPaletteSources, MainWindow, TestServerSession, Conversation) throws -> Void
	) async throws {
		try await MenuContentViewTests().withChannelMenu { controller, window, session, _ in
			let channel = try #require(session.findConversationOrCreate("#palette"))
			session.markAsLoggedIn()
			channel.activate()
			window.select(channel)
			try body(controller.services.commandPaletteSources, window, session, channel)
		}
	}

	@Test("A slash command is put in the message field with what was typed after it, and nothing is sent", arguments: [
		("top", "/topic "),
		("/topic", "/topic "),
		("/topic Hello there", "/topic Hello there"),
	])
	func slashCommandsAreOnlyPrefilled(query: String, line: String) async throws {
		try await withSelectedChannel { sources, window, session, _ in
			let sent = session.sentLines.count
			sources.perform(.slashCommand(name: "topic"), query)
			#expect(window.inputTextField.attributedStringValue.string == line)
			#expect(session.sentLines.count == sent)
		}
	}

	@Test("With nothing selected slash commands are listed as unavailable and change no field")
	func slashCommandsNeedASelection() async throws {
		try await MenuContentViewTests().withChannelMenu { controller, window, session, _ in
			try #require(window.selectedItem == nil)
			let sources = controller.services.commandPaletteSources
			#expect(sources.slashCommands().isEmpty == false)
			#expect(sources.slashCommands().filter(\.isEnabled).isEmpty)
			sources.perform(.slashCommand(name: "topic"), "/topic")
			#expect(window.inputTextField.attributedStringValue.string.isEmpty)

			window.select(session.findConversationOrCreate("#palette"))
			#expect(sources.slashCommands().filter { $0.isEnabled == false }.isEmpty)
		}
	}

	@Test("Every server's conversations are listed, and one is selected by its identifier")
	func conversationsOfEveryServer() async throws {
		try await MenuContentViewTests().withChannelMenu { controller, window, session, other in
			let near = try #require(session.findConversationOrCreate("#near"))
			let far = try #require(other.findConversationOrCreate("#far"))
			window.select(near)
			let sources = controller.services.commandPaletteSources

			#expect(sources.conversations().contains { $0 === far })
			#expect(sources.selectedSessionID() == session.uniqueIdentifier)
			sources.perform(.conversation(id: far.uniqueIdentifier), "far")
			#expect(window.selectedConversation === far)
			sources.perform(.conversation(id: "gone"), "far")
			#expect(window.selectedConversation === far)
		}
	}

	@Test("Every page of the Settings window has a row")
	func settingsPages() {
		let rows = TestAppServices.host.commandPaletteSources.settingsPanes()
		#expect(rows.map(\.action) == SettingsDestination.builtIn.map { .settings($0.id) })
	}

	@Test("Every symbol the rows draw exists in the system catalog")
	func symbolNamesResolve() async throws {
		try await withSelectedChannel { sources, _, _, _ in
			let entries = sources.menuCommands() + sources.slashCommands() + sources.settingsPanes()
			let names = Set(entries.map(\.symbolName))
			let unavailable = names.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
			#expect(unavailable.isEmpty, "Unavailable symbols: \(unavailable.sorted())")
		}
	}
}
