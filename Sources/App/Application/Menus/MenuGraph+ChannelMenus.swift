// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension MenuGraph {
	private static let favoriteEntry = Entry.item(
		String(localized: .Sidebar.pinFavorite), .toggleFavorite, #selector(MenuActionController.toggleFavorite(_:))
	)

	private static let notificationsEntry = Entry.item(
		String(localized: .MainWindow.menuNotifications), .conversationNotifications, children: [
			.item(
				String(localized: .MainWindow.menuNotificationsAllMessages),
				.notifyAllMessages,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.item(
				String(localized: .MainWindow.menuNotificationsMentionsOnly),
				.notifyMentionsOnly,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuNotificationsMuteOneHour),
				.muteForOneHour,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.item(
				String(localized: .MainWindow.menuNotificationsMuteEightHours),
				.muteForEightHours,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.item(
				String(localized: .MainWindow.menuNotificationsMuteUntilTomorrow),
				.muteUntilTomorrow,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.item(
				String(localized: .MainWindow.menuNotificationsMuteUntilTurnedOff),
				.muteUntilTurnedOff,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuNotificationsUnmute),
				.unmuteConversation,
				#selector(MenuActionController.changeConversationNotifications(_:))
			),
		]
	)

	private static let uploadEntry = Entry.item(
		String(localized: .MainWindow.menuUploadFile), .uploadFile, #selector(MenuActionController.uploadFile(_:))
	)

	/// The Channel menu, which the sidebar and the transcript offer as well.
	static let channelEntries: [Entry] = [
		favoriteEntry,
		notificationsEntry,
		uploadEntry,
		.separator(),
		.item(String(localized: .MainWindow.menuChannelJoin), .joinChannel, #selector(MenuActionController.joinChannel(_:))),
		.item(String(localized: .MainWindow.menuChannelLeave), .leaveChannel, #selector(MenuActionController.leaveConversation(_:))),
		.separator(),
		.item(String(localized: .MainWindow.menuServerAddChannel), .addChannel, #selector(MenuActionController.addChannel(_:))),
		.item(
			String(localized: .MainWindow.menuChannelDelete),
			.deleteChannel,
			#selector(MenuActionController.deleteConversation(_:))
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuChannelViewLogs),
			.viewConversationLogs,
			#selector(MenuActionController.openConversationLogs(_:)),
			key: "l",
			modifiers: [.command, .shift]
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuChannelModifyTopic),
			.modifyTopic,
			#selector(MenuActionController.showChannelModifyTopicSheet(_:)),
			key: "t"
		),
		.item(String(localized: .MainWindow.menuChannelModes), .modes, children: [
			.item(
				String(localized: .MainWindow.menuChannelModeModerated),
				.channelModeModerated,
				#selector(MenuActionController.toggleChannelModerationMode(_:))
			),
			.item(
				String(localized: .MainWindow.menuChannelModeInviteOnly),
				.channelModeInviteOnly,
				#selector(MenuActionController.toggleChannelInviteMode(_:))
			),
			.separator(),
			.item(
				String(localized: .MainWindow.menuChannelModeManageAll),
				.channelModeManageAll,
				#selector(MenuActionController.showChannelModifyModesSheet(_:))
			),
		]),
		.separator(),
		.item(
			String(localized: .MainWindow.menuChannelBans),
			.bans,
			#selector(MenuActionController.showChannelMaskList(_:)),
			key: "b",
			modifiers: [.command, .shift]
		),
		.item(
			String(localized: .MainWindow.menuChannelBanExceptions),
			.banExceptions,
			#selector(MenuActionController.showChannelBanExceptionList(_:)),
			key: "e",
			modifiers: [.command, .shift]
		),
		.item(
			String(localized: .MainWindow.menuChannelInviteExceptions),
			.inviteExceptions,
			#selector(MenuActionController.showChannelInviteExceptionList(_:)),
			key: "i",
			modifiers: [.command, .shift]
		),
		.item(String(localized: .MainWindow.menuChannelQuiets), .quiets, #selector(MenuActionController.showChannelQuietList(_:))),
		.separator(),
		.item(
			String(localized: .MainWindow.menuChannelProperties),
			.channelProperties,
			#selector(MenuActionController.showChannelPropertiesSheet(_:)),
			key: ",",
			modifiers: [.command, .option]
		),
		.separator(),
		.item(
			String(localized: .MainWindow.menuChannelCopyUniqueIdentifier),
			.copyChannelIdentifier,
			#selector(MenuActionController.copyUniqueIdentifier(_:))
		),
	]

	/** The menu for a one-to-one conversation.

	 View Logs carries no key equivalent here. Channel ▸ View Logs sends the same
	 action, validates for a one-to-one conversation too, and already answers
	 Shift-Command-L. Two menu-bar items on one shortcut leave AppKit to pick
	 one of them. */
	static let directEntries: [Entry] = [
		favoriteEntry,
		notificationsEntry,
		uploadEntry,
		.separator(),
		.item(String(localized: .MainWindow.menuQueryClose), .closeQuery, #selector(MenuActionController.leaveConversation(_:))),
		.separator(),
		.item(
			String(localized: .MainWindow.menuQueryLogs),
			.viewConversationLogs,
			#selector(MenuActionController.openConversationLogs(_:))
		),
	]
}
