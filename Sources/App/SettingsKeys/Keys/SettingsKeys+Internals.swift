// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

nonisolated extension SettingsKeys {
	/// Bookkeeping the application keeps about itself, and the handful of keys
	/// AppKit or a vendored library reads out of `UserDefaults.standard`.
	enum Internals {
		private static let group = "Internals -> "

		/** How many times the application has been launched.

		 The count is raised on every launch and read back as an `Int`, so it is
		 bounded the way the other counts are:
		 `Int32.max` launches is past any real number of them, and the launch
		 scrub drops a stored value above it. */
		static let runCount = SettingsKey(
			group + "Run Count",
			default: UInt(0),
			traits: [.unregistered, .excludedFromExport],
			validation: { $0 <= UInt(Int32.max) }
		)

		static let runTime = SettingsKey(
			group + "Run Time",
			default: 0.0,
			traits: [.unregistered, .excludedFromExport]
		)

		/// Which pane the Settings window reopens on. Restored state of one
		/// window, so it is not part of the catalogue.
		static let selectedSettingsPane = SettingsKey(
			group + "Selected Settings Pane",
			default: "",
			traits: [.unregistered, .uncatalogued]
		)

		/// Foundation reads the per-app language override from the standard domain
		/// under its own name. Leave it unregistered so the global language
		/// setting remains inherited.
		static let appLanguages = SettingsKey(
			"AppleLanguages",
			default: [String](),
			storage: .standard,
			traits: [.unregistered, .excludedFromExport]
		)

		/** App Nap is read by AppKit out of the application's own domain under
		 its own name, so unlike everything else this one genuinely belongs in
		 `.standard`. The declaration is what says so; it used to be an
		 undocumented exception at the call site. */
		static let appSleepDisabled = SettingsKey(
			"NSAppSleepDisabled",
			default: false,
			storage: .standard,
			traits: [.unregistered, .uncatalogued]
		)

		static let all: [any AnySettingsKey] = [
			runCount, runTime, selectedSettingsPane, appSleepDisabled, appLanguages,
		]
	}
}

nonisolated extension SettingsKeys {
	/// Key families whose individual names are made at runtime.
	enum Families {
		/** Per-window saved frames.

		 AppKit writes these itself, under its own prefix plus the window's
		 autosave name, into the application's own domain -- so the pattern is
		 the one `NSWindow.saveFrame(usingName:)` uses and nothing else. */
		static let windowFrames = SettingsKeyFamily(
			"NSWindow Frame ",
			storage: .standard,
			traits: .excludedFromExport
		)

		/// "Do not ask me again" flags, one per prompt, each with the answer it
		/// was given recorded beside it.
		static let alertSuppression = SettingsKeyFamily(
			"Alerts -> ",
			traits: .excludedFromExport
		)

		static let mainWindowState = SettingsKeyFamily(
			"Main Window -> ",
			traits: [.excludedFromExport, .uncatalogued]
		)

		static let all: [SettingsKeyFamily] = [windowFrames, alertSuppression, mainWindowState]
	}
}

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
