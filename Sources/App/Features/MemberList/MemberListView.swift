// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// SwiftUI owns the member column and its profile. The native table supplies
/// selection and the pointer hit-testing needed to follow a profile on scroll.
struct MemberListView: View {
	@Bindable var model: MemberList
	let theme: ThemeStore
	/// The native member commands the rows run.
	let commands: MenuActionController?
	private let settings = ObservableSettings.shared

	/** No title band and no toolbar items of its own: the window's inspector
	 toggle is the only control over the column. A profile opens from a row's
	 context menu or its accessibility action, anchored to that row. The table's
	 group names the list and counts its members for Accessibility clients. */
	var body: some View {
		MemberListTableContent(model: model, commands: commands)
			/* The system's inspector material by default, showing through the
			 table's clear rows. The theme's opaque chrome ground is drawn only when
			 the reader asks the theme to carry the window's chrome. */
			.background {
				if settings[SettingsKeys.Appearance.themesWindowChrome] {
					Rectangle()
						.fill(Color(nsColor: theme.chromeBackground))
						.ignoresSafeArea(.container, edges: .top)
				}
			}
			.onDisappear { model.hideProfile() }
	}
}

/// The native table, redrawn for every membership and presentation change.
private struct MemberListTableContent: View {
	let model: MemberList
	let commands: MenuActionController?
	private let settings = ObservableSettings.shared

	var body: some View {
		MemberListTable(
			model: model,
			commands: commands,
			revision: model.presentationRevision,
			selection: model.selectedMemberIDs,
			profileMember: model.memberShowingProfile,
			followsProfileOnScroll: settings[SettingsKeys.Appearance.memberListUpdatesPopoverOnScroll]
		)
	}
}
