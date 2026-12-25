// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// Bookkeeping the application keeps about itself, and the handful of keys
	/// AppKit or a vendored library reads out of `UserDefaults.standard`.
	enum Internals {
		private static let group = "Internals -> "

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
			traits: [.unregistered, .excludedFromExport],
			shown: .in(.general, as: .Settings.appLanguage)
		)

		/** App Nap is read by AppKit out of the application's own domain under
		 its own name, so unlike everything else this one genuinely belongs in
		 `.standard`. */
		static let appSleepDisabled = SettingsKey(
			"NSAppSleepDisabled",
			default: false,
			storage: .standard,
			traits: [.unregistered, .uncatalogued],
			shown: .in(.advanced, as: .Settings.hiddenAppNap)
		)

		static let all: [any AnySettingsKey] = [
			selectedSettingsPane, appSleepDisabled, appLanguages,
		]
	}
}
