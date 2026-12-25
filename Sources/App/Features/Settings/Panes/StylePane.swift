// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Style row: the transcript theme, the colours and spacing it draws with,
/// and what the transcript shows.
struct StylePane: View {
	/// The non-key controls this form exposes to Settings search. Colour roles
	/// come from the same table that draws their wells, so new roles are found.
	static var searchLabels: [LocalizedStringResource] {
		[.TranscriptTheme.themeName, .TranscriptTheme.theme, .TranscriptTheme.layout, .TranscriptTheme.lines,
		 .TranscriptTheme.bubbles, .TranscriptTheme.importTheme, .TranscriptTheme.exportTheme,
		 .TranscriptTheme.colors, .TranscriptTheme.light, .TranscriptTheme.dark, .TranscriptTheme.defaultColors,
		 .TranscriptTheme.lineSpacing, .TranscriptTheme.messageSpacing, .TranscriptTheme.horizontalPadding,
		 .Settings.styleFontLabel, .Settings.styleFontChange, .Settings.styleNicknameFormatLabel,
		 .Settings.styleTimestampFormatLabel, .Settings.restoreDefaults]
			+ TranscriptThemeColorRole.all.map(\.title)
	}

	private static let scrollbackPresets = [
		"1000", "2000", "3000", "4000", "5000", "10000", "20000", "30000", "40000", "50000",
	]

	let model: SettingsModel

	var body: some View {
		TranscriptThemeSection(model: model)

		Section {
			TranscriptColorGrid(model: model)
			SettingsToggle(
				SettingsKeys.Appearance.themesWindowChrome,
				note: .Settings.styleThemesWindowChromeNote
			)
		} header: {
			Text(.TranscriptTheme.colors)
		} footer: {
			VStack(alignment: .leading, spacing: UISpacing.tight) {
				Text(.TranscriptTheme.roleColorNote)
				Text(.TranscriptTheme.roleColorSystemNote)
			}
		}

		TranscriptLayoutSection(model: model)

		Section {
			SettingsToggle(SettingsKeys.Messages.autoAddUnreadMarker)
			SettingsToggle(SettingsKeys.Messages.showDateChanges)
			SettingsToggle(SettingsKeys.Messages.showJoinLeave)
			SettingsToggle(SettingsKeys.Messages.showInlineMedia)
			SettingsToggle(SettingsKeys.Messages.showServerProfiles, note: .Settings.styleShowServerProfilesNote)
			SettingsToggle(SettingsKeys.Messages.disableNicknameColorHashing)
			SettingsToggle(SettingsKeys.Connection.displayServerMOTD)
		} header: {
			Text(.Settings.headingGeneral)
		}

		Section {
			let saveLimit = SettingsKeys.Logging.scrollbackSaveLimit

			LabeledContent {
				SettingsComboField(
					title: saveLimit.title,
					presets: Self.scrollbackPresets,
					value: model.settings.numberField(for: saveLimit)
				)
			} label: {
				Text(saveLimit.title)
			}
		} header: {
			Text(.Settings.styleHeadingScrollback)
		} footer: {
			Text(.Settings.styleScrollbackSaveLimitNote)
		}
	}
}
