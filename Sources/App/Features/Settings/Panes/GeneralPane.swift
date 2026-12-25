// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The General row: the language the application runs in, how it asks
/// questions and opens editors, the questions it asks on quit and on sleep,
/// and what it does on launch.
struct GeneralPane: View {
	@Bindable var model: SettingsModel

	var body: some View {
		Section {
			Picker(selection: $model.appLanguage) {
				ForEach(AppLanguage.allCases, id: \.self) { language in
					Text(language.title).tag(language)
				}
			} label: {
				Text(SettingsKeys.Internals.appLanguages.title)
			}
			.accessibilityIdentifier(AccessibilityIdentifier.settingsAppLanguage)
		} footer: {
			Text(.Settings.languageRestartHelp)
		}

		Section {
			Picker(selection: model.settings.binding(for: SettingsKeys.Interaction.style)) {
				ForEach(InteractionStyle.allCases, id: \.self) { style in
					Text(style.displayName).tag(style)
						.accessibilityIdentifier(AccessibilityIdentifier.settingsInteractionStyle(String(describing: style)))
				}
			} label: {
				Text(SettingsKeys.Interaction.style.title)
			}
			.accessibilityIdentifier(AccessibilityIdentifier.settingsInteractionStyle)
		} header: {
			Text(.Settings.generalHeadingQuestions)
		} footer: {
			Text(.Settings.generalQuestionsNote)
		}

		Section {
			SettingsToggle(SettingsKeys.Connection.confirmQuit)
				.accessibilityIdentifier(AccessibilityIdentifier.settingsConfirmQuit)
			SettingsToggle(
				SettingsKeys.Connection.preventSleepWhileConnected,
				note: .Settings.preventSleepExplanation
			)
			SettingsToggle(
				SettingsKeys.Connection.disconnectOnSleep,
				note: .Settings.generalDisconnectOnSleepNote
			)
		}

		Section {
			SettingsToggle(SettingsKeys.Connection.awayOnScreenSleep)
			SettingsToggle(SettingsKeys.Connection.awayOnIdle, note: .Settings.generalAwayOnIdleNote)
			idleAwayRows
		} header: {
			Text(.Settings.generalHeadingAway)
		}

		Section {
			SettingsToggle(SettingsKeys.Spotlight.indexConversations, note: .Settings.generalSpotlightNote)
			SettingsToggle(
				SettingsKeys.Spotlight.indexDirectMessages,
				note: .Settings.generalSpotlightDirectMessagesNote,
				isEnabled: model.settings[SettingsKeys.Spotlight.indexConversations]
			)
		} header: {
			Text(.Settings.generalHeadingSpotlight)
		}

		Section {
			SettingsToggle(SettingsKeys.Connection.rejoinOnKick)
			SettingsToggle(SettingsKeys.Connection.autojoinOnInvite)
		} header: {
			Text(.Settings.generalHeadingChannels)
		}

		Section {
			SettingsToggle(SettingsKeys.Logging.reloadScrollbackOnLaunch)
			SettingsToggle(SettingsKeys.Appearance.rememberDirectConversations)
		} header: {
			Text(.Settings.generalHeadingOnLaunch)
		}

		SettingsRecoverySection(session: model.dependencies.transfer)
	}

	/// The idle threshold and message, drawn disabled while idle-away is off.
	@ViewBuilder
	private var idleAwayRows: some View {
		let isEnabled = model.settings[SettingsKeys.Connection.awayOnIdle]
		let minutes = model.settings.binding(for: SettingsKeys.Connection.idleAwayMinutes)
		let message = SettingsKeys.Connection.idleAwayMessage

		Stepper(
			value: minutes,
			in: IdleAwayDecision.minimumMinutes ... IdleAwayDecision.maximumMinutes,
			step: 1
		) {
			Text(.Settings.generalAwayIdleMinutes(Int(IdleAwayDecision.clampedMinutes(minutes.wrappedValue))))
		}
		.disabled(isEnabled == false)

		TextField(text: model.settings.binding(for: message)) {
			Text(message.title)
		}
		.accessibilityLabel(Text(message.title))
		.disabled(isEnabled == false)
	}
}
