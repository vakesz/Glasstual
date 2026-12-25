// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** What the application has to redo, as a set of independent obligations.

 The raw values are runtime state only -- nothing persists, exports or sends
 them -- so they are renumbered freely whenever a case comes or goes. */
nonisolated struct SettingsReloadAction: OptionSet, Sendable {
	let rawValue: UInt

	static let appearance = Self(rawValue: 1 << 0)
	static let dockIconBadges = Self(rawValue: 1 << 1)
	static let highlightKeywords = Self(rawValue: 1 << 2)
	static let highlightLogging = Self(rawValue: 1 << 3)
	static let inputHistoryScope = Self(rawValue: 1 << 4)
	static let logTranscripts = Self(rawValue: 1 << 5)
	static let memberList = Self(rawValue: 1 << 6)
	static let memberListSortOrder = Self(rawValue: 1 << 7)
	static let memberListUserBadges = Self(rawValue: 1 << 8)
	static let settingsChanged = Self(rawValue: 1 << 9)
	static let scrollbackSaveLimit = Self(rawValue: 1 << 10)
	static let scrollbackVisibleLimit = Self(rawValue: 1 << 11)
	static let sidebar = Self(rawValue: 1 << 12)
	static let sidebarUnreadBadges = Self(rawValue: 1 << 13)
	static let style = Self(rawValue: 1 << 14)
	static let textDirection = Self(rawValue: 1 << 15)
	static let textFieldFontSize = Self(rawValue: 1 << 16)
	static let transcriptSettings = Self(rawValue: 1 << 17)
	static let serverProfiles = Self(rawValue: 1 << 18)
	static let inputDrafts = Self(rawValue: 1 << 19)

	/** What one write does not ask for.

	 `settingsChanged` is the coarse "read everything again" broadcast, and
	 `highlightKeywords` rewrites the very list a control may still be editing --
	 dropping the blank row being typed into and reordering the rest under the
	 cursor. Both belong to the end of a settings session, which asks for them
	 when it closes, and to an import, which changes many keys at once. */
	static let wholeSessionOnly: Self = [.settingsChanged, .highlightKeywords]
}
