// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The Notifications row: what interrupts, whether it makes a sound and
 whether it counts on the Dock.

 Four switches, the way Messages has four. Muting one conversation is not here
 because it is not an application-wide choice: it belongs to that server or
 channel, and lives in its properties sheet. */
struct NotificationsPane: View {
	@Bindable var model: SettingsModel

	var body: some View {
		Section {
			SettingsToggle(SettingsKeys.Notifications.notifyAboutMentions, note: .Settings.notificationsMuteNote)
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
