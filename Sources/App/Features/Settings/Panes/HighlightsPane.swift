// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Highlights row: how a keyword is matched, and the two lists of words
/// that raise and suppress a highlight.
struct HighlightsPane: View {
	let model: SettingsModel

	private var usesRegularExpression: Bool {
		model.settings[SettingsKeys.Highlights.matchingMethod] == .regularExpression
	}

	var body: some View {
		Section {
			Picker(selection: model.settings.binding(for: SettingsKeys.Highlights.matchingMethod)) {
				Text(.Settings.highlightsMatchTypePartial)
					.tag(NicknameHighlightMatchMode.partial)
				Text(.Settings.highlightsMatchTypeExact)
					.tag(NicknameHighlightMatchMode.exact)
				Text(.Settings.highlightsMatchTypeRegex)
					.tag(NicknameHighlightMatchMode.regularExpression)
			} label: {
				Text(SettingsKeys.Highlights.matchingMethod.title)
			}
			.accessibilityLabel(Text(SettingsKeys.Highlights.matchingMethod.title))

			SettingsToggle(
				SettingsKeys.Highlights.trackLocalNickname,
				isEnabled: usesRegularExpression == false
			)
		}

		Section {
			SettingsToggle(SettingsKeys.Logging.logHighlights)
		} footer: {
			Text(.Settings.highlightsKeepMentionsNote)
		}

		Section {
			SettingsKeywordList(
				title: SettingsKeys.Highlights.matchKeywords.title,
				addLabel: .Settings.highlightsAddKeyword,
				removeLabel: .Settings.highlightsRemoveKeyword,
				keywords: model.settings.binding(for: SettingsKeys.Highlights.matchKeywords),
				usesRegularExpression: usesRegularExpression
			)
		} header: {
			Text(SettingsKeys.Highlights.matchKeywords.title)
		}

		Section {
			SettingsKeywordList(
				title: SettingsKeys.Highlights.excludeKeywords.title,
				addLabel: .Settings.highlightsAddExcluded,
				removeLabel: .Settings.highlightsRemoveExcluded,
				keywords: model.settings.binding(for: SettingsKeys.Highlights.excludeKeywords)
			)
			.disabled(usesRegularExpression)
		} header: {
			Text(SettingsKeys.Highlights.excludeKeywords.title)
		}
	}
}
