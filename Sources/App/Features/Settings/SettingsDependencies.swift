// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What the Settings window edits besides the settings themselves, and what it
/// tells about a change.
@MainActor
struct SettingsDependencies {
	/// The transcript theme the Style pane edits.
	let themeStore: ThemeStore
	/// The download folder and the transfers it applies to.
	let fileTransfers: FileTransferStore
	let messageRules: MessageRules
	/// The import, export or recovery in progress, shared with the main window.
	let transfer: SettingsTransferSession
	/// The field being typed in, which quitting completes.
	let editing: SettingsEditingSession
	/// Makes the running application act on a changed setting.
	let reloads: SettingsReloadPerformer
	let fileLogAlerts: FileLogAlerts
	/// The connections the panes list, and the certificates they trust.
	let chatServices: ChatServices
}
