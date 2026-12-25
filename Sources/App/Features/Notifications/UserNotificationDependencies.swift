// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What answering a notification acts on. The controller is made while the
/// application is still launching, before any of these, so each is read when it
/// is needed.
@MainActor
struct UserNotificationDependencies {
	let chatSession: () -> ChatSession?
	let mainWindow: () -> MainWindow?
	let fileTransfers: () -> FileTransferStore
	let showNotificationSettings: () -> Void
	/// Shows an alert on the main window and returns the button chosen.
	let presentAlert: (AlertRequest) async -> AlertResponse
}
