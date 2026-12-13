// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Performs the reloads a changed setting obliges the application to make.

 The one place allowed to sequence application-wide reloads;
 `SettingsKeys` only announces obligations. */
@MainActor
enum SettingsReloadPerformer {
	static func perform(forKeys keys: [String]) {
		perform(SettingsReload.action(forKeys: keys))
	}

	/** Reloads what `reloadAction` names.

	 The order is the only reason this is a sequence rather than one post: the
	 appearance and the theme are what everything else resolves its colours
	 against, and the connections hold the counts and the orderings the window
	 draws, so both have to be current before an owner is told to redraw. What an
	 owner does with the announcement is that owner's own business. */
	static func perform(_ reloadAction: SettingsReloadAction) {
		guard reloadAction.isEmpty == false else { return }

		/* First, and not by an observer of the request below: the `.style`
		 redraw runs in whichever order the observers are called, and it reads
		 this snapshot to render. */
		if reloadAction.contains(.transcriptSettings) {
			AppServices.transcriptSettings.refresh()
		}

		if reloadAction.contains(.appearance) {
			AppServices.appearance.updateAppearance()
			/* Ahead of the redraws: they resolve theme colours against the
			 snapshot the controller publishes, and the notification
			 `updateAppearance` posts would only reach it a turn later. */
			AppServices.theme.appearanceDidChange()
		}

		if reloadAction.contains(.style) {
			AppServices.theme.reload()
		}

		if reloadAction.contains(.highlightKeywords) {
			SettingsKeys.Highlights.cleanUpStoredKeywords()
		}

		AppServices.chatSession?.settingsChanged(reloadAction)

		NotificationCenter.default.post(SettingsReloadRequest(action: reloadAction))
	}
}
