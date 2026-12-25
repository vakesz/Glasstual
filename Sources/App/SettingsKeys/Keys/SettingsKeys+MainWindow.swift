// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

nonisolated extension SettingsKeys {
	/// Where the main window last was and what it was showing. Restored state,
	/// not settings, so the whole family stays out of an exported file.
	enum MainWindow {
		private static let group = "Main Window -> "

		static let sidebarVisible = SettingsKey(
			group + "Sidebar Visible",
			default: true,
			traits: [.unregistered, .excludedFromExport]
		)

		static let memberListVisible = SettingsKey(
			group + "Member List Visible",
			default: true,
			traits: [.unregistered, .excludedFromExport]
		)

		static let sidebarSelection = SettingsKey(
			group + "Sidebar Selection",
			default: "",
			traits: [.unregistered, .excludedFromExport]
		)

		static let sidebarWidthRange = 200.0 ... 400.0

		/// Where the user last left the sidebar's edge, in points.
		static let sidebarWidth = SettingsKey(
			group + "Sidebar Width",
			default: 220.0,
			traits: [.unregistered, .excludedFromExport],
			validation: { sidebarWidthRange.contains($0) }
		)

		static let memberListWidthRange = 160.0 ... 500.0

		/// Where the user last left the member list's edge, in points.
		static let memberListWidth = SettingsKey(
			group + "Member List Width",
			default: 200.0,
			traits: [.unregistered, .excludedFromExport],
			validation: { memberListWidthRange.contains($0) }
		)

		/// Whether the sidebar's Favorites section is open.
		static let favoritesExpanded = SettingsKey(
			group + "Favorites Expanded",
			default: true,
			traits: [.unregistered, .excludedFromExport]
		)

		/// How far the View menu's font size commands may take the transcript.
		static let textSizeMultiplierRange = 0.5 ... 3.0

		/// The transcript zoom the View menu last left, so Increase and
		/// Decrease Font Size survive a relaunch the way the column widths do.
		static let textSizeMultiplier = SettingsKey(
			group + "Text Size Multiplier",
			default: 1.0,
			traits: [.unregistered, .excludedFromExport],
			validation: { textSizeMultiplierRange.contains($0) }
		)

		static let all: [any AnySettingsKey] = [
			sidebarVisible, memberListVisible, sidebarSelection, sidebarWidth,
			memberListWidth, favoritesExpanded, textSizeMultiplier,
		]
	}
}
