// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Advanced row: where transcripts are written, which links messages may
/// open, and the handful of settings that are only worth changing on purpose.
struct AdvancedPane: View {
	private static let scrollbackPresets = [
		"100", "500", "1000", "1500", "2000", "2500", "3000", "3500", "4000", "4500", "5000",
	]

	let model: SettingsModel

	private var logsToDisk: Bool {
		model.settings[SettingsKeys.Logging.logToDisk]
	}

	var body: some View {
		Section {
			SettingsToggle(SettingsKeys.Logging.logToDisk)
			SettingsFolderPicker(
				label: .Settings.logLocationFolderLabel,
				accessibilityLabel: .Settings.transcriptFolder,
				folder: model.transcriptFolder,
				emptyTitle: .Settings.noLogLocationSelected,
				select: { model.selectTranscriptFolder() },
				clear: { model.clearTranscriptFolder() }
			)
			.disabled(logsToDisk == false)
		} header: {
			Text(SettingsPane.logLocation.title)
		}

		linkTypes

		Section {
			SettingsToggle(SettingsKeys.Commands.developerMode)
			Button(.Settings.hiddenResetWarnings) {
				AlertSuppression.resetAll()
			}
			SettingsToggle(
				SettingsKeys.Internals.appSleepDisabled,
				isOn: model.settings.invertedBinding(for: SettingsKeys.Internals.appSleepDisabled)
			)
			SettingsToggle(SettingsKeys.Logging.loadHistoryLazily)
			scrollbackLimitRow
		} header: {
			Text(SettingsPane.advanced.title)
		} footer: {
			VStack(alignment: .leading, spacing: UISpacing.tight) {
				Text(.Settings.hiddenWarning)
				Text(.Settings.hiddenRestartNote)
			}
		}
	}

	private var linkTypes: some View {
		let allowsEveryType = model.settings[SettingsKeys.LinkSchemes.permitAny]

		return Section {
			LabeledContent {
				HStack(spacing: UISpacing.regular) {
					schemeField(for: SettingsKeys.LinkSchemes.permittedDefault)
					Button(.Settings.interfaceReset) {
						SettingsEditingSession.shared.finishEditing()
						model.settings.reset(SettingsKeys.LinkSchemes.permittedDefault)
					}
					.help(Text(.Settings.advancedResetLinkTypes))
					.accessibilityLabel(Text(.Settings.advancedResetLinkTypes))
				}
			} label: {
				Text(SettingsKeys.LinkSchemes.permittedDefault.title)
				Text(.Settings.advancedLinkTypesNote)
			}
			.disabled(allowsEveryType)
			LabeledContent {
				schemeField(for: SettingsKeys.LinkSchemes.permitted)
			} label: {
				Text(SettingsKeys.LinkSchemes.permitted.title)
			}
			.disabled(allowsEveryType)
			SettingsToggle(SettingsKeys.LinkSchemes.permitAny, note: .Settings.advancedAllowEveryLinkTypeNote)
		} header: {
			Text(.Settings.advancedHeadingLinks)
		}
	}

	private func schemeField(for key: SettingsKey<[String]>) -> some View {
		SettingsCommittedField(title: key.title, value: model.settings.schemeField(for: key))
	}

	private var scrollbackLimitRow: some View {
		let key = SettingsKeys.Logging.scrollbackVisibleLimit

		return LabeledContent {
			SettingsComboField(
				title: key.title,
				presets: Self.scrollbackPresets,
				value: model.settings.numberField(for: key)
			)
		} label: {
			Text(key.title)
			Text(.Settings.hiddenScrollbackVisibleLimitNote)
		}
	}
}
