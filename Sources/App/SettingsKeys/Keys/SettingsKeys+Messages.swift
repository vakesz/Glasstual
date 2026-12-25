// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// What is shown in a conversation, and how incoming text is treated.
	enum Messages {
		private static let group = "Messages -> "

		static let showDateChanges = SettingsKey(
			group + "Show Date Changes",
			default: true,
			shown: .in(.style, as: .Settings.styleShowDateChanges),
			reload: [.style, .transcriptSettings]
		)

		/// Profile pictures in the member list follow this setting too.
		static let showInlineMedia = SettingsKey(
			group + "Show Inline Media",
			default: false,
			shown: .in(.style, as: .TranscriptTheme.showInlineImages),
			reload: [.style, .transcriptSettings, .memberList]
		)

		static let showJoinLeave = SettingsKey(
			group + "Show Join Leave",
			default: true,
			shown: .in(.style, as: .Settings.styleShowJoinLeave),
			reload: .style
		)

		static let autoAddUnreadMarker = SettingsKey(
			group + "Auto Add Scrollback Mark",
			default: true,
			shown: .in(.style, as: .Settings.styleAutoScrollbackMarker)
		)

		static let copyOnSelect = SettingsKey(
			group + "Copy On Select",
			default: false,
			shown: .in(.controls, as: .Settings.controlsCopyOnSelect)
		)

		static let removeAllFormatting = SettingsKey(
			group + "Remove All Formatting",
			default: false,
			shown: .in(.incomingData, as: .Settings.incomingDataRemoveFormatting)
		)

		/// The transcript lays a line out for the direction it is written in, so
		/// the direction is a style change as well as an input one.
		static let rightToLeftFormatting = SettingsKey(
			group + "Right To Left Formatting",
			default: false,
			shown: .in(.interface, as: .Settings.interfaceRightToLeftText),
			reload: [.style, .textDirection]
		)

		static let replyToCTCPRequests = SettingsKey(
			group + "Reply To CTCP Requests",
			default: true,
			shown: .in(.incomingData, as: .Settings.incomingDataReplyCtcp)
		)

		/// Whether a CTCP `VERSION` reply names the version number as well as
		/// the application. Off, the reply says which client this is and
		/// nothing that narrows down which release, and so which known flaws.
		static let ctcpRevealsClientVersion = SettingsKey(
			group + "CTCP Reveals Client Version",
			default: false,
			shown: .in(.incomingData, as: .Settings.incomingDataIncludeClientVersion)
		)

		/// What a CTCP `USERINFO` query is answered with. Empty by default: the
		/// real name is shown to the server already, and any peer may ask.
		static let ctcpUserInfoReply = SettingsKey(
			group + "CTCP User Info Reply",
			default: "",
			shown: .in(.incomingData, as: .Settings.incomingDataUserInfoReply),
			validation: { $0.count <= 400 }
		)

		static let detectHighlightSpam = SettingsKey(
			group + "Detect Highlight Spam",
			default: true,
			shown: .in(.incomingData, as: .Settings.incomingDataHighlightSpam),
			reload: .transcriptSettings
		)

		static let filterUnicodeTextSpam = SettingsKey(
			group + "Filter Unicode Text Spam",
			default: false,
			shown: .in(.incomingData, as: .Settings.incomingDataUnicodeSpam),
			reload: [.style, .transcriptSettings]
		)

		static let openBrowserInBackground = SettingsKey(
			group + "Open Browser In Background",
			default: false,
			shown: .in(.controls, as: .Settings.controlsOpenLinksInBackground)
		)

		/// Whether the names, pictures and colours people set on the server
		/// (`draft/metadata-2`) are asked for and shown. Off, nothing is
		/// subscribed to. A change makes each connection subscribe or
		/// unsubscribe, and what is already drawn comes and goes.
		static let showServerProfiles = SettingsKey(
			group + "Show Server Profiles",
			default: true,
			shown: .in(.style, as: .Settings.styleShowServerProfiles),
			reload: [.serverProfiles, .style, .memberList]
		)

		static let disableNicknameColorHashing = SettingsKey(
			group + "Disable Nickname Color Hashing",
			default: false,
			shown: .in(.style, as: .Settings.styleDisableNicknameColors),
			reload: .style
		)

		static let nicknameColorStyleOverrides = UntypedSettingsKey(
			group + "Nickname Color Overrides", validation: SettingsValueRepair.nicknameColors
		)

		static let all: [any AnySettingsKey] = [
			showDateChanges, showInlineMedia, showJoinLeave, autoAddUnreadMarker, copyOnSelect,
			removeAllFormatting, rightToLeftFormatting, replyToCTCPRequests, detectHighlightSpam,
			filterUnicodeTextSpam, openBrowserInBackground, disableNicknameColorHashing,
			nicknameColorStyleOverrides, ctcpRevealsClientVersion, ctcpUserInfoReply, showServerProfiles,
		]
	}
}
