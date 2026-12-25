// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation

/// What the palette lists and what choosing a row does. The application
/// supplies it, so a test can drive the palette without a window.
struct CommandPaletteSources {
	var conversations: @MainActor () -> [Conversation] = { [] }
	/// The connection the main window has selected, whose conversations rank
	/// before those of the others.
	var selectedSessionID: @MainActor () -> String? = { nil }
	var menuCommands: @MainActor () -> [CommandPaletteEntry] = { [] }
	var slashCommands: @MainActor () -> [CommandPaletteEntry] = { [] }
	var settingsPanes: @MainActor () -> [CommandPaletteEntry] = { [] }
	/// Carries out an action. The query comes along because a slash command keeps
	/// the arguments that were typed after its name.
	var perform: @MainActor (_ action: CommandPaletteEntry.Action, _ query: String) -> Void = { _, _ in }
}

/** The search the palette is showing.

 The panel is opened and closed from outside, so the state it draws follows the
 session list and the selection rather than the window. */
@MainActor
@Observable
final class CommandPaletteModel {
	/// Every change starts again from the best match.
	var searchText = "" {
		didSet {
			guard searchText != oldValue else { return }
			selectedResultID = nil
			refreshDisplayedResults()
		}
	}

	private(set) var displayedResults: [CommandPaletteEntry] = []
	var selectedResultID: CommandPaletteEntry.ID?

	@ObservationIgnored private var entries: [CommandPaletteEntry] = []
	@ObservationIgnored private let sources: CommandPaletteSources
	@ObservationIgnored private let notifications = NotificationSubscriptions()

	init(sources: CommandPaletteSources) {
		self.sources = sources
		notifications.observe(ChatSessionListWasModified.self) { [weak self] _ in
			self?.reloadResults()
		}
		notifications.observe(ServerSessionConversationListWasModified.self) { [weak self] _ in
			self?.reloadResults()
		}
		notifications.observe(MainWindowSelectionChanged.self) { [weak self] _ in
			self?.reloadResults()
		}
		reloadResults()
	}

	/// Moves the selection by `offset`, stopping at either end: the list is read
	/// top to bottom, and wrapping from the last match back to the first looks
	/// like the arrow key did nothing.
	func selectRelativeResult(offset: Int) {
		guard displayedResults.isEmpty == false else { return }
		let currentIndex = selectedResultID.flatMap { selectedID in
			displayedResults.firstIndex { $0.id == selectedID }
		} ?? 0
		let nextIndex = min(max(currentIndex + offset, 0), displayedResults.count - 1)
		selectedResultID = displayedResults[nextIndex].id
	}

	var selectedResult: CommandPaletteEntry? {
		guard let selectedResultID else { return displayedResults.first }
		return displayedResults.first { $0.id == selectedResultID }
	}

	private func refreshDisplayedResults() {
		displayedResults = CommandPaletteRanking.matches(entries, query: searchText)

		if let selectedResultID,
		   displayedResults.contains(where: { $0.id == selectedResultID })
		{
			return
		}
		selectedResultID = displayedResults.first?.id
	}

	/// Asks every source again, and admits each entry once.
	func reloadResults() {
		let selectedSessionID = sources.selectedSessionID()
		let conversations = sources.conversations().map {
			CommandPaletteEntry(conversation: $0, selectedSessionID: selectedSessionID)
		}
		var admitted: Set<CommandPaletteEntry.ID> = []
		entries = (conversations + sources.menuCommands() + sources.slashCommands() + sources.settingsPanes())
			.filter { admitted.insert($0.id).inserted }
		refreshDisplayedResults()
	}

	/** Carries out `entry` and calls `dismiss` first, which gives the keyboard
	 back to the window the action is for.

	 The row was listed a while ago, so its entry is looked up again. One that has
	 gone away or cannot run now does nothing, and the palette stays open. */
	func choose(_ entry: CommandPaletteEntry?, dismiss: () -> Void) {
		guard let entry else { return }
		reloadResults()
		guard entries.contains(where: { $0.id == entry.id && $0.isEnabled }) else { return }
		dismiss()
		sources.perform(entry.action, searchText)
	}

	isolated deinit {
		notifications.cancelAll()
	}
}

/** The command palette's panel, and the search it is showing.

 There is one panel, and asking for it again searches afresh rather than adding
 a second window. That is why this is observable: the scene root reads the search
 through it, so a replacement redraws the window that is already up. */
@MainActor
@Observable
final class CommandPaletteWindow {
	private(set) var current: CommandPaletteModel?

	@ObservationIgnored private let scenes: ApplicationScenes
	@ObservationIgnored private let makeModel: @MainActor () -> CommandPaletteModel

	init(scenes: ApplicationScenes, makeModel: @escaping @MainActor () -> CommandPaletteModel) {
		self.scenes = scenes
		self.makeModel = makeModel
	}

	func open() {
		if let current {
			current.reloadResults()
		} else {
			current = makeModel()
		}
		scenes.open(ApplicationSceneID.commandPalette)
	}

	func didClose() {
		current = nil
	}
}
