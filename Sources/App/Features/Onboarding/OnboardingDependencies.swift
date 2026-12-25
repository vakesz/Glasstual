// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What the onboarding flow writes its accepted choices into. The chat session
/// and the window are read when a connection is created, because the window can
/// be restored before either is ready.
@MainActor
struct OnboardingDependencies {
	let theme: ThemeStore
	/// Applies the appearance the person chose to the running application.
	let settingsReloads: SettingsReloadPerformer
	let chatSession: () -> ChatSession?
	let mainWindow: () -> MainWindow?
}
