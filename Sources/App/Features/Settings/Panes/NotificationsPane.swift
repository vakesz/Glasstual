// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The Notifications row: what interrupts, whether it makes a sound and
 whether it counts on the Dock.

 Muting one conversation and choosing what it notifies about are not here,
 because they are not application-wide choices: they are in the conversation's
 menu and in Channel Properties. */
struct NotificationsPane: View {
	@Bindable var model: SettingsModel

	var body: some View {
		Section {
			SettingsToggle(SettingsKeys.Notifications.notifyAboutMentions)
			SettingsToggle(
				SettingsKeys.Notifications.notifyAboutChannelMessages,
				note: .Settings.notificationsMuteNote
			)
			/* The row asks whether sounds play; the setting records whether they
			 are muted, under the name the menu command writes. */
			SettingsToggle(
				SettingsKeys.Notifications.soundIsMuted,
				isOn: model.settings.invertedBinding(for: SettingsKeys.Notifications.soundIsMuted)
			)
		} header: {
			Text(.Settings.notificationsHeadingAlerts)
		}

		Section {
			SettingsToggle(SettingsKeys.Notifications.displayDockBadge)
			SettingsToggle(SettingsKeys.Notifications.publicMessageCountOnDockBadge)
		} header: {
			Text(.Settings.notificationsHeadingDockIcon)
		}

		Section {
			SettingsToggle(SettingsKeys.Notifications.postWhileInFocus)
		} header: {
			Text(.Settings.notificationsHeadingDelivery)
		}

		Section {
			SettingsToggle(
				SettingsKeys.Notifications.announceToVoiceOver,
				note: .Settings.notificationsAnnounceVoiceoverNote
			)
		} header: {
			Text(.Settings.notificationsHeadingAccessibility)
		}
	}
}
