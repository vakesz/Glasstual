// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// Window chrome and the two sidebars.
	enum Appearance {
		private static let group = "Appearance -> "

		static let preferredAppearance = SettingsKey(
			group + "Preferred Appearance",
			default: PreferredAppearance.inherited,
			shown: .in(.interface, as: .Settings.interfaceAppearanceLabel),
			reload: .appearance
		)

		static let memberListSortFavorsServerStaff = SettingsKey(
			group + "Member List Sort Favors Server Staff",
			default: false,
			shown: .in(.interface, as: .Settings.interfaceStaffAtTop),
			reload: .memberListSortOrder
		)

		static let memberListUpdatesPopoverOnScroll = SettingsKey(
			group + "Member List Updates Popover On Scroll",
			default: true,
			shown: .in(.interface, as: .Settings.interfacePopoverUpdatesOnScroll)
		)

		/** The largest channel a WHO sweep still tracks away status in.

		 The Settings slider is a `Double`, so the bound has to be a count that
		 survives that round trip exactly: `Int(Double(UInt(Int.max)))` is one
		 past `Int.max` and traps. `Int32.max` is exact as a `Double`, and no
		 channel comes within seven orders of magnitude of it. */
		static let trackUserAwayStatusMaximumChannelSize = SettingsKey(
			group + "Track User Away Status Maximum Channel Size",
			default: UInt(300),
			shown: .in(.floodControl, as: .Settings.floodControlWhoLimitLabel),
			validation: { $0 <= UInt(Int32.max) }
		)

		/// Whether moving to the next or previous conversation stays inside the
		/// selected server rather than running through the whole sidebar.
		static let conversationNavigationIsServerSpecific = SettingsKey(
			group + "Conversation Navigation Is Server Specific",
			default: true,
			shown: .in(.controls, as: .Settings.controlsNavigationServerSpecific)
		)

		static let connectOnDoubleClick = SettingsKey(
			group + "Connect On Double Click",
			default: false,
			shown: .in(.controls, as: .Settings.controlsConnectOnDoubleClick)
		)

		static let disconnectOnDoubleClick = SettingsKey(
			group + "Disconnect On Double Click",
			default: false,
			shown: .in(.controls, as: .Settings.controlsDisconnectOnDoubleClick)
		)

		static let joinOnDoubleClick = SettingsKey(
			group + "Join On Double Click",
			default: false,
			shown: .in(.controls, as: .Settings.controlsJoinOnDoubleClick)
		)

		static let leaveOnDoubleClick = SettingsKey(
			group + "Leave On Double Click",
			default: false,
			shown: .in(.controls, as: .Settings.controlsLeaveOnDoubleClick)
		)

		/// Whether one-to-one conversations survive a quit: kept in the server's
		/// configuration, and their scrollback reloaded on the next launch.
		static let rememberDirectConversations = SettingsKey(
			group + "Remember Direct Conversations",
			default: false,
			shown: .in(.general, as: .Settings.generalRememberQueries)
		)

		/// Whether the sidebar and the member list draw the transcript theme's
		/// opaque chrome ground. Off, they use the system's sidebar and
		/// inspector material.
		static let themesWindowChrome = SettingsKey(
			group + "Themes Window Chrome",
			default: false,
			shown: .in(.style, as: .Settings.styleThemesWindowChrome),
			reload: [.sidebar, .memberList]
		)

		static let all: [any AnySettingsKey] = [
			preferredAppearance, themesWindowChrome,
			memberListSortFavorsServerStaff, memberListUpdatesPopoverOnScroll,
			trackUserAwayStatusMaximumChannelSize,
			conversationNavigationIsServerSpecific, connectOnDoubleClick, disconnectOnDoubleClick,
			joinOnDoubleClick, leaveOnDoubleClick, rememberDirectConversations,
		]
	}
}

/** What the window chrome follows.

 The case order is the order the appearance picker offers, because the picker
 builds its rows from `allCases`. The conformance is here rather than beside the
 picker because the synthesis only happens in the file that declares the enum. */
enum PreferredAppearance: UInt, CaseIterable, Sendable {
	case inherited
	case light
	case dark
}

extension PreferredAppearance: SettingEnum {}

extension PreferredAppearance {
	/// What the appearance picker calls this choice.
	var displayName: LocalizedStringResource {
		switch self {
		case .inherited: .SettingsLabels.interfaceAppearanceSystem
		case .light: .SettingsLabels.interfaceAppearanceLight
		case .dark: .SettingsLabels.interfaceAppearanceDark
		}
	}
}
