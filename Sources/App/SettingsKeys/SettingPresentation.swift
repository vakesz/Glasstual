// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Where Settings shows a key, and the words it puts beside the control.

 The control, the Settings search and an import preview all read the same
 title, so none of them can name a setting differently. */
nonisolated struct SettingPresentation: Sendable {
	let pane: SettingsPane
	let title: LocalizedStringResource

	static func `in`(_ pane: SettingsPane, as title: LocalizedStringResource) -> Self {
		Self(pane: pane, title: title)
	}
}

nonisolated extension AnySettingsKey {
	/// What Settings calls the key. A control may only be built from a key that
	/// declares where it is shown.
	var title: LocalizedStringResource {
		guard let shown else {
			assertionFailure("\(name) has a control but declares no presentation")
			return LocalizedStringResource(stringLiteral: name)
		}
		return shown.title
	}
}

nonisolated extension SettingsKeys {
	/// The keys one pane shows, in the order they are declared.
	static func keys(shownIn pane: SettingsPane) -> [any AnySettingsKey] {
		allKeys.filter { $0.shown?.pane == pane }
	}

	/// What Settings calls a stored name, or `nil` for one no pane shows.
	static func displayName(forKeyNamed name: String) -> String? {
		key(named: name)?.shown.map { String(localized: $0.title) }
	}
}
