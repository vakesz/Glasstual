// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The sidebar column: the server list and, at its foot, Add Server.

 The foot holds the one command that is about the list itself, the way
 Reminders keeps Add List under its lists; the File menu offers it as well.
 Every other command is in the menu bar (the system's sidebars carry no
 Settings or overflow buttons). */
struct MainWindowSidebar: View {
	@Bindable var sidebar: Sidebar
	let redirectTyping: (String) -> Void
	let addServer: () -> Void

	private let settings = ObservableSettings.shared

	var body: some View {
		SidebarView(model: sidebar, redirectTyping: redirectTyping)
			.safeAreaInset(edge: .bottom, spacing: 0) {
				addServerButton
			}
			/* The system's sidebar material by default. The theme's own chrome
			 ground, opaque, is drawn only when the reader asks the theme to
			 carry the window's chrome. */
			.background {
				if settings[SettingsKeys.Appearance.themesWindowChrome] {
					Rectangle()
						.fill(Color(nsColor: AppServices.theme.chromeBackground))
						.ignoresSafeArea(.container, edges: .top)
				}
			}
	}

	private var addServerButton: some View {
		Button(String(localized: .MainWindow.toolbarAddServer), systemImage: "plus.circle") {
			addServer()
		}
		.buttonStyle(.borderless)
		.foregroundStyle(.secondary)
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, UISpacing.wide)
		.padding(.vertical, UISpacing.regular)
		.accessibilityIdentifier(AccessibilityIdentifier.toolbarAddServer)
	}
}
