// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Commands row: which connections a command reaches, and the words the
/// channel commands send on the user's behalf.
struct CommandsPane: View {
	let model: SettingsModel

	var body: some View {
		Section {
			SettingsToggle(SettingsKeys.Commands.amsgAllConnections)
			SettingsToggle(SettingsKeys.Commands.awayAllConnections)
			SettingsToggle(SettingsKeys.Commands.nickAllConnections)
			SettingsToggle(SettingsKeys.Commands.clearAllConnections)
			SettingsToggle(SettingsKeys.Commands.giveFocusOnMessageCommand)
			Picker(selection: model.settings.binding(for: SettingsKeys.Commands.noticeDestination)) {
				Text(.Settings.commandScopeNoticeServerConsole)
					.tag(NoticeSendLocation.serverConsole)
				Text(.Settings.commandScopeNoticeSelectedChannel)
					.tag(NoticeSendLocation.selectedConversation)
				Text(.Settings.commandScopeNoticeQuery)
					.tag(NoticeSendLocation.directConversation)
			} label: {
				Text(SettingsKeys.Commands.noticeDestination.title)
			}
			.pickerStyle(.radioGroup)
		} header: {
			Text(SettingsPane.commandScope.title)
		}

		Section {
			Picker(selection: model.settings.binding(for: SettingsKeys.Commands.banFormat)) {
				Text(.Settings.channelManagementBanFormatWhnin)
					.tag(HostmaskBanFormat.whnin)
				Text(.Settings.channelManagementBanFormatWhainn)
					.tag(HostmaskBanFormat.whainn)
				Text(.Settings.channelManagementBanFormatWhanni)
					.tag(HostmaskBanFormat.whanni)
				Text(.Settings.channelManagementBanFormatExact)
					.tag(HostmaskBanFormat.exact)
			} label: {
				Text(SettingsKeys.Commands.banFormat.title)
			}
			SettingsTextRow(SettingsKeys.Commands.kickMessage)
		} header: {
			Text(SettingsPane.channelManagement.title)
		} footer: {
			Text(.Settings.channelManagementBanFormatNote)
		}
	}
}
