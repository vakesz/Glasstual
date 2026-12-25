// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Observation

/** The window's search focus and its connection row.

 The keyboard focus of the sidebar's search field, and what the connection row
 above the conversation shows. They are here so a change to either redraws the
 chrome and nothing else -- the columns and the sheet chain are on models of
 their own. */
@MainActor
@Observable
final class MainWindowChrome {
	/** Mirrors the sidebar search field's focus. The root view keeps it in step
	 with its `@FocusState` in both directions, so setting it is what moves the
	 keyboard into the field and clicking away is what clears it. */
	var isSearchFieldFocused = false
	var connection: MainWindowConnectionPresentation?

	/// Puts the keyboard in the sidebar filter field. The command palette has
	/// a command of its own.
	func focusSearchField() {
		isSearchFieldFocused = true
	}
}
