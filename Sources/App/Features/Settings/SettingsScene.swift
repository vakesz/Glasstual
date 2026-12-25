// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Observation
import SwiftUI

/// The pane the Settings window is asked to show, and a count that tells one
/// request from the next one for the same pane.
@MainActor
@Observable
final class SettingsSceneRequest {
	/// `nil` asks for the pane the window was left on.
	private(set) var pane: SettingsPane?
	private(set) var revision = 0

	func open(_ pane: SettingsPane?) {
		self.pane = pane
		revision &+= 1
	}
}

/// The `Settings` scene, as a named type like every other application scene.
struct SettingsScene: Scene {
	let request: SettingsSceneRequest
	let makeModel: () -> SettingsModel

	var body: some Scene {
		Settings {
			SettingsSceneRoot(request: request, makeModel: makeModel)
		}
		/* Like System Settings, the window keeps one width and grows only
		 taller: the root view fixes the width and bounds the height. */
		.windowResizability(.contentSize)
	}
}

/// Makes the model as the window opens. The scene, and this view with it, is
/// declared before the default settings are registered, and the model reads them.
private struct SettingsSceneRoot: View {
	let request: SettingsSceneRequest
	let makeModel: () -> SettingsModel

	var body: some View {
		SettingsSceneContent(request: request, model: makeModel())
	}
}

private struct SettingsSceneContent: View {
	let request: SettingsSceneRequest
	@State var model: SettingsModel

	var body: some View {
		/* No frame here: `SettingsRootView` declares the window's minimum,
		 ideal and maximum size, and a second frame would only fight it. */
		SettingsRootView(model: model)
			.onAppear {
				model.activate(showing: request.pane)
			}
			.onChange(of: request.revision) {
				model.activate(showing: request.pane)
			}
			.onDisappear {
				model.deactivate()
			}
	}
}
