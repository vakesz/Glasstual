// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Counts what the editor asked the window to do.
@MainActor
private final class RecordingConfigurationDisplay: ConfigurationDisplay {
	private(set) var expandedSessions: [String] = []
	private(set) var sidebarRefreshes = 0
	private(set) var themeReloads = 0
	private(set) var nicknameColorChanges = 0

	func expandSession(_ session: ServerSession) {
		expandedSessions.append(session.uniqueIdentifier)
	}

	func sidebarNeedsRefresh() {
		sidebarRefreshes += 1
	}

	func reloadTheme() {
		themeReloads += 1
	}

	func nicknameColorsDidChange() {
		nicknameColorChanges += 1
	}
}

/// The one way the windows, the sheets and the configuration commands save.
@MainActor
@Suite("Configuration editor")
struct ConfigurationEditorTests {
	private let display = RecordingConfigurationDisplay()
	private let fixture = ChatEnvironmentFixture()

	private var editor: ConfigurationEditor {
		let display = display
		let chatSession = fixture.chatSession
		return ConfigurationEditor(chatSession: { chatSession }, display: { display })
	}

	private static func configuration() -> ServerConfig {
		var config = ServerConfig(connectionName: "Example")
		config.nickname = "ada"
		config.username = "ada"
		config.realName = "Ada"
		config.serverList = [ServerEndpoint(serverAddress: "irc.example.test", serverPort: 6697)]
		return config
	}

	private func session(_ config: ServerConfig) -> ServerSession {
		ServerSession(config: config, environment: fixture.environment)
	}

	@Test("The window and /serverconfig store the same configuration")
	func windowAndCommandStoreTheSame() throws {
		let config = Self.configuration()
		let fromWindow = session(config)
		let fromCommand = session(config)

		let model = ServerPropertiesModel(config: config)
		model.config.nickname = "grace"
		try editor.save(server: #require(model.submittedConfig()), to: fromWindow)
		let lines = ConfigurationCommands(editor: editor).performServerConfiguration("nickname grace", on: fromCommand)

		#expect(lines.count == 1)
		#expect(fromWindow.config.nickname == "grace")
		#expect(fromWindow.config == fromCommand.config)
		#expect(display.sidebarRefreshes == 2)
	}

	@Test("Transcripts are redrawn only where the encoding changed")
	func onlyAnEncodingChangeRedraws() {
		let session = session(Self.configuration())

		var config = session.config
		config.connectionName = "Renamed"
		editor.apply(server: config, to: session)
		#expect(display.themeReloads == 0)

		config = session.config
		config.primaryEncoding = String.Encoding.isoLatin1.rawValue
		editor.apply(server: config, to: session)
		#expect(display.themeReloads == 1)
	}

	@Test("Saving a new connection adds it and opens its row")
	func newConnectionIsAdded() throws {
		editor.save(server: Self.configuration(), to: nil)

		let added = try #require(fixture.chatSession.sessions.first)
		#expect(fixture.chatSession.sessions.count == 1)
		#expect(added.config.connectionName == "Example")
		#expect(display.expandedSessions == [added.uniqueIdentifier])
	}

	@Test("A pinned nickname colour redraws the transcripts and the member list")
	func nicknameColorRedraws() {
		editor.nicknameColorsChanged()

		#expect(display.themeReloads == 1)
		#expect(display.nicknameColorChanges == 1)
	}
}
