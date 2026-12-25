// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/** The Mentions window, and what it is showing.

 One window for every server: a mention is looked for by who said it and when,
 and the server is a filter over the list. */
@MainActor
final class MentionsWindow {
	let model: MentionsModel

	private let scenes: ApplicationScenes

	init(model: MentionsModel, scenes: ApplicationScenes) {
		self.model = model
		self.scenes = scenes
	}

	/// Opens the list narrowed to `session`, or brings it forward.
	func open(for session: ServerSession?) {
		model.show(server: session?.uniqueIdentifier)
		scenes.open(ApplicationSceneID.mentions)
	}
}

struct MentionsScene: Scene {
	let window: MentionsWindow

	var body: some Scene {
		WindowGroup(
			String(localized: .Mentions.windowTitle),
			id: ApplicationSceneID.mentions,
			for: SingletonSceneValue.self
		) { _ in
			MentionsView(model: window.model)
				.isSceneWindow(ApplicationSceneID.mentions)
		} defaultValue: { .instance }
			.defaultSize(width: 820, height: 480)
			// The command that opens the window decides which server it shows.
			.restorationBehavior(.disabled)
	}
}
