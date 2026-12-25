// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Performs the reloads a changed setting obliges the application to make.

 The one place allowed to sequence application-wide reloads;
 `SettingsKeys` only announces obligations. */
@MainActor
final class SettingsReloadPerformer {
	private let transcriptSettings: TranscriptSettingsStore
	private let appearance: Appearance
	private let theme: ThemeStore
	private let mentions: () -> Mentions
	private let chatSession: () -> ChatSession?

	init(
		transcriptSettings: TranscriptSettingsStore,
		appearance: Appearance,
		theme: ThemeStore,
		mentions: @escaping () -> Mentions,
		chatSession: @escaping () -> ChatSession?
	) {
		self.transcriptSettings = transcriptSettings
		self.appearance = appearance
		self.theme = theme
		self.mentions = mentions
		self.chatSession = chatSession
	}

	func perform(forKeys keys: [String]) {
		perform(SettingsReload.action(forKeys: keys))
	}

	/** Reloads what `reloadAction` names.

	 The order is the only reason this is a sequence rather than one post: the
	 appearance and the theme are what everything else resolves its colours
	 against, and the connections hold the counts and the orderings the window
	 draws, so both have to be current before an owner is told to redraw. What an
	 owner does with the announcement is that owner's own business. */
	func perform(_ reloadAction: SettingsReloadAction) {
		guard reloadAction.isEmpty == false else { return }

		/* First, and not by an observer of the request below: the `.style`
		 redraw runs in whichever order the observers are called, and it reads
		 this snapshot to render. */
		if reloadAction.contains(.transcriptSettings) {
			transcriptSettings.refresh()
		}

		if reloadAction.contains(.appearance) {
			appearance.updateAppearance()
			/* Ahead of the redraws: they resolve theme colours against the
			 snapshot the controller publishes, and the notification
			 `updateAppearance` posts would only reach it a turn later. */
			theme.appearanceDidChange()
		}

		if reloadAction.contains(.style) {
			theme.reload()
		}

		if reloadAction.contains(.highlightKeywords) {
			SettingsKeys.Highlights.cleanUpStoredKeywords()
		}

		if reloadAction.contains(.highlightLogging) {
			mentions().settingDidChange()
		}

		chatSession()?.settingsChanged(reloadAction)

		NotificationCenter.default.post(SettingsReloadRequest(action: reloadAction))
	}
}
