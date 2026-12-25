// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension AppServices {
	/// What the command palette lists from the running application, and how it
	/// acts on it.
	var commandPaletteSources: CommandPaletteSources {
		CommandPaletteSources(
			conversations: { [weak self] in self?.chatSession?.sessions.flatMap(\.conversationList) ?? [] },
			selectedSessionID: { [weak self] in self?.mainWindow?.selectedSession?.uniqueIdentifier },
			menuCommands: { [weak self] in self?.menuCommandSearch?.entries() ?? [] },
			slashCommands: { [weak self] in self?.slashCommandEntries() ?? [] },
			settingsPanes: { SettingsDestination.builtIn.map(CommandPaletteEntry.init(settings:)) },
			perform: { [weak self] action, query in self?.perform(action, query: query) }
		)
	}

	private var menuCommandSearch: MenuCommandSearch? {
		guard mainWindow != nil else { return nil }
		return menuController.map { MenuCommandSearch(controller: $0) }
	}

	/// Whether a slash command has a message field to go to: one belongs to the
	/// selected row, and a sheet covers it.
	private var acceptsSlashCommands: Bool {
		mainWindow?.selectedItem != nil && mainWindow?.attachedSheet == nil
	}

	private func slashCommandEntries() -> [CommandPaletteEntry] {
		let isEnabled = acceptsSlashCommands
		return SlashCommandCatalog.all(
			includingDeveloperCommands: SettingsKeys.Commands.developerMode.value,
			scriptCommands: scripts.commandNames
		).map { CommandPaletteEntry(slashCommand: $0, isEnabled: isEnabled) }
	}

	private func perform(_ action: CommandPaletteEntry.Action, query: String) {
		switch action {
		case let .conversation(identifier):
			menuController?.showItem(withIdentifier: identifier)
		case let .menuCommand(command):
			menuCommandSearch?.perform(command)
		case let .slashCommand(name):
			guard acceptsSlashCommands, let mainWindow else { return }
			ApplicationForeground.bringForward(mainWindow)
			mainWindow.prefillInput(SlashCommandCatalog.line(for: name, typedAs: query), selecting: nil)
		case let .settings(pane):
			scenes.openSettings(pane)
		}
	}
}
