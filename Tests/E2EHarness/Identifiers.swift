// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** What the harness finds windows and system panels by. The application's own
 identifiers are ``AccessibilityIdentifier``, which the harness compiles from
 `Sources/App/Platform`. Lookups go by identifiers only: never by title, label,
 position or the language the application runs in. */
extension AccessibilityIdentifier {
	/// SwiftUI names the Settings window itself, so the harness knows it as
	/// the window that holds the Settings sidebar.
	static let settingsWindow = settingsSidebar
	/// The Server Properties window, known by its Save button.
	static let serverProperties = serverPropertiesSave
	/// SwiftUI names the search window itself, so the harness knows it as
	/// the window that holds the filters button.
	static let scrollbackSearchWindow = scrollbackSearchFilters
	/// SwiftUI names the People window itself, so the harness knows it as
	/// the window that holds the People list.
	static let addressBookWindow = addressBookList
	/// SwiftUI names the Mentions window itself, so the harness knows it as
	/// the window that holds the list of mentions.
	static let mentionsWindow = mentionsTable
	/// SwiftUI names the command palette's panel itself, so the harness knows it
	/// as the window that holds the search field.
	static let commandPaletteWindow = commandPaletteField
}

/// The identifiers macOS gives its save and open panels, their default button
/// and the column browser that lists the folder they show.
enum SystemPanelIdentifier {
	static let save = "save-panel"
	static let open = "open-panel"
	static let defaultButton = "OKButton"
	static let browser = "ColumnView"
}

/** The settings keys the harness seeds. The harness does not link the
 application, so it holds the literals; `SettingsKeyNamingTests` pins them. */
enum SettingsKey {
	static let serverSessions = "Sessions -> Server Sessions"
	static let confirmQuit = "Connection -> Confirm Quit"
	static let onboardingCompleted = "Identity -> Onboarding Completed"
	static let nickname = "Identity -> Nickname"
	static let realName = "Identity -> Real Name"
	static let username = "Identity -> Username"
	static let interactionStyle = "Interaction -> Style"
	static let transcriptTheme = "Theme -> Transcript Theme"
	static let preferredAppearance = "Appearance -> Preferred Appearance"
	static let notifyAboutMentions = "Notifications -> Notify About Mentions"
	static let displayDockBadge = "Notifications -> Display Dock Badge"
}
