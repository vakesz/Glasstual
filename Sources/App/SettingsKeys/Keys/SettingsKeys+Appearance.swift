// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// Window chrome and the two sidebars.
	enum Appearance {
		private static let group = "Appearance -> "

		static let preferredAppearance = SettingsKey(
			group + "Preferred Appearance",
			default: PreferredAppearance.inherited
		)

		static let memberListNoModeSymbol = SettingsKey(group + "Member List No Mode Symbol", default: true)
		static let memberListSortFavorsServerStaff = SettingsKey(
			group + "Member List Sort Favors Server Staff",
			default: false
		)

		static let memberListUpdatesPopoverOnScroll = SettingsKey(
			group + "Member List Updates Popover On Scroll",
			default: true
		)

		static let conversationTrackingIncludesModeSymbol = SettingsKey(
			group + "Conversation Tracking Includes Mode Symbol",
			default: false
		)

		/** The largest channel a WHO sweep still tracks away status in.

		 The Settings slider is a `Double`, so the bound has to be a count that
		 survives that round trip exactly: `Int(Double(UInt(Int.max)))` is one
		 past `Int.max` and traps. `Int32.max` is exact as a `Double`, and no
		 channel comes within seven orders of magnitude of it. */
		static let trackUserAwayStatusMaximumChannelSize = SettingsKey(
			group + "Track User Away Status Maximum Channel Size",
			default: UInt(300),
			validation: { $0 <= UInt(Int32.max) }
		)

		/// Whether moving to the next or previous conversation stays inside the
		/// selected server rather than running through the whole sidebar.
		static let conversationNavigationIsServerSpecific = SettingsKey(
			group + "Conversation Navigation Is Server Specific",
			default: true
		)

		static let connectOnDoubleClick = SettingsKey(group + "Connect On Double Click", default: false)
		static let disconnectOnDoubleClick = SettingsKey(
			group + "Disconnect On Double Click",
			default: false
		)

		static let joinOnDoubleClick = SettingsKey(group + "Join On Double Click", default: false)
		static let leaveOnDoubleClick = SettingsKey(group + "Leave On Double Click", default: false)

		/// Whether one-to-one conversations survive a quit: kept in the server's
		/// configuration, and their scrollback reloaded on the next launch.
		static let rememberDirectConversations = SettingsKey(
			group + "Remember Direct Conversations",
			default: false
		)

		/// Whether the sidebar and the member list draw the transcript theme's
		/// opaque chrome ground. Off, they use the system's sidebar and
		/// inspector material.
		static let themesWindowChrome = SettingsKey(group + "Themes Window Chrome", default: false)

		static let all: [any AnySettingsKey] = [
			preferredAppearance, memberListNoModeSymbol, themesWindowChrome,
			memberListSortFavorsServerStaff, memberListUpdatesPopoverOnScroll,
			conversationTrackingIncludesModeSymbol, trackUserAwayStatusMaximumChannelSize,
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

nonisolated extension SettingsKeys {
	/// The complete native transcript appearance.
	enum Theme {
		private static let group = "Theme -> "

		/// The complete native transcript theme, encoded as an XML property list.
		/// Keeping it as one value makes edits atomic and lets settings export
		/// carry exactly the same document as the dedicated theme exporter.
		static let transcriptTheme = SettingsKey(group + "Transcript Theme", default: Data(), validation: { data in
			guard !data.isEmpty else { return true }
			guard let root = try? PropertyListSerialization
				.propertyList(from: data, options: [], format: nil) as? [String: Any],
				let version = root["formatVersion"].flatMap({ Int.settingValue(from: $0) }) else { return false }
			// Future themes stay byte-for-byte intact while this build renders its fallback.
			if version > TranscriptTheme.currentFormatVersion {
				return true
			}
			// Everything else a stored document has to satisfy is what reading it says.
			return (try? TranscriptTheme.decoded(from: data)) != nil
		})
		static let all: [any AnySettingsKey] = [transcriptTheme]
	}
}

/** The user-list mode badges, keyed by the mode symbol they colour.

 The symbol, the setting key and the shipped colour are one declaration
 here rather than three literal lists in as many files. */
nonisolated enum UserListModeBadge: String, CaseIterable, Sendable {
	case ircOperator = "+y"
	case channelOwner = "+q"
	case superOperator = "+a"
	case normalOperator = "+o"
	case halfOperator = "+h"
	case voiced = "+v"

	var modeSymbol: String {
		rawValue
	}

	private var defaultColor: SettingsColor {
		switch self {
		case .ircOperator: SettingsColor(red: 0.632, green: 0.335, blue: 0.226)
		case .channelOwner: SettingsColor(red: 0.726, green: 0.0, blue: 0.0)
		case .superOperator: SettingsColor(red: 0.613, green: 0.0, blue: 0.347)
		case .normalOperator: SettingsColor(red: 0.351, green: 0.199, blue: 0.609)
		case .halfOperator: SettingsColor(red: 0.066, green: 0.488, blue: 0.074)
		case .voiced: SettingsColor(red: 0.199, green: 0.480, blue: 0.609)
		}
	}

	var settingsKey: SettingsKey<SettingsColor> {
		SettingsKey(SettingsKeys.Badges.group + "Mode Badge Colors -> \(rawValue)", default: defaultColor)
	}
}

nonisolated extension SettingsKeys {
	/// The colour wells in the "User List" and "Server List" settings panes.
	enum Badges {
		/// Not private, unlike every other domain's: the mode badges build their
		/// own names from it, beside the mode symbol and colour they belong to.
		static let group = "Badges -> "

		static let userListMode = UserListModeBadge.allCases.map(\.settingsKey)

		/** Unregistered on purpose: with nothing stored the server-list cell uses
		 the colour its appearance defines, which changes with the window's
		 active state and so cannot be written as a fixed default. Read it with
		 `storedColor(for:)`, not `color(for:)`. */
		static let sidebarUnreadHighlight = SettingsKey(
			group + "Sidebar Unread Highlight",
			default: SettingsColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0),
			traits: .unregistered
		)

		static let all: [any AnySettingsKey] = userListMode + [sidebarUnreadHighlight]
	}
}

/** What the settings call each user-list mode.

 The pane's colour wells and the inventory that gives every bound key a
 user-facing name read the same declaration, so a mode cannot be spelled one
 way beside its colour and another in an import preview. */
extension UserListModeBadge {
	var displayName: LocalizedStringResource {
		switch self {
		case .ircOperator: .SettingsLabels.interfaceModeServerStaff
		case .channelOwner: .SettingsLabels.interfaceModeChannelOwner
		case .superOperator: .SettingsLabels.interfaceModeChannelAdministrator
		case .normalOperator: .SettingsLabels.interfaceModeChannelOperator
		case .halfOperator: .SettingsLabels.interfaceModeChannelHalfOperator
		case .voiced: .SettingsLabels.interfaceModeVoicedUser
		}
	}
}
