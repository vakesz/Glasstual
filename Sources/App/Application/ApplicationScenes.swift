// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

enum ApplicationSceneID {
	static let addressBook = "address-book"
	static let channelMaskList = "channel-ban-list"
	static let commandPalette = "command-palette"
	static let fileTransfers = "file-transfers"
	static let onboarding = "onboarding"
	static let scrollbackSearch = "scrollback-search"
	static let serverChannelList = "server-channel-list"
	static let serverProperties = "server-properties"
	static let mentions = "mentions"
	static let transcriptLogViewer = "transcript-log-viewer"
}

/** Stable identity for a window group that presents one logical window.

 `Window` scenes currently fail to open through an AppKit-hosted scene
 representation, and ``SceneWindows`` keeps the group to one window. */
enum SingletonSceneValue: String, Codable, Hashable {
	case instance
}

/** Every scene the application declares.

 Each feature's scene is handed the window sessions that feature owns, so the
 shell installs and opens windows without knowing what any of them is showing. */
private struct ApplicationSceneGraph: Scene {
	let settingsRequest: SettingsSceneRequest
	let sceneWindows: SceneWindows
	let services: AppServices

	var body: some Scene {
		Group {
			windows
		}
		.environment(\.sceneWindows, sceneWindows)
		SettingsScene(request: settingsRequest, makeModel: services.makeSettingsModel)
	}

	@SceneBuilder private var windows: some Scene {
		AddressBookScene(windows: services.addressBooks)
		ChannelMaskListScene(window: services.channelMaskList)
		CommandPaletteScene(window: services.commandPalette)
		FileTransferListScene(center: services.fileTransfers)
		OnboardingScene(makeModel: services.makeOnboardingModel)
		ScrollbackSearchScene(window: services.scrollbackSearch)
		ServerChannelListScene(windows: services.serverChannelLists)
		ServerPropertiesScene(windows: services.serverProperties)
		MentionsScene(window: services.mentionsWindow)
		TranscriptLogViewerScene(window: services.transcriptLogViewer)
	}
}

/** Installs the SwiftUI scenes in the AppKit-hosted application, and opens and
 dismisses them by scene id.

 What a window is showing belongs to the feature that owns its session, which
 is why nothing here names one. Until the scenes are installed there is no
 window to open, and every request does nothing. */
@MainActor
final class ApplicationScenes {
	private let settingsRequest = SettingsSceneRequest()
	private let sceneWindows = SceneWindows()

	/** One represented scene graph keeps registration and presentation in one
	 environment instead of building the same AppKit bridge for every feature. */
	private var representation: NSHostingSceneRepresentation<ApplicationSceneGraph>?

	/// The application keeps the scene graph, and with it `services`, until the
	/// process exits.
	func install(in application: NSApplication, services: AppServices) {
		guard representation == nil else { return }
		let representation = NSHostingSceneRepresentation { [settingsRequest, sceneWindows] in
			ApplicationSceneGraph(settingsRequest: settingsRequest, sceneWindows: sceneWindows, services: services)
		}
		self.representation = representation
		application.addSceneRepresentation(representation)
	}

	/// Opens the one window of a scene, or brings it forward when it is already
	/// up.
	func open(_ sceneID: String) {
		guard sceneWindows.bringForward(SceneWindows.Key(sceneID: sceneID, value: nil)) == false else { return }
		representation?.environment.openWindow(id: sceneID)
	}

	/// Opens the window a keyed scene shows for `value`, or brings that window
	/// forward when it is already up.
	func open(_ sceneID: String, value: String) {
		guard sceneWindows.bringForward(SceneWindows.Key(sceneID: sceneID, value: value)) == false else { return }
		representation?.environment.openWindow(id: sceneID, value: value)
	}

	func dismiss(_ sceneID: String) {
		sceneWindows.close(SceneWindows.Key(sceneID: sceneID, value: nil))
	}

	func dismiss(_ sceneID: String, value: String) {
		sceneWindows.close(SceneWindows.Key(sceneID: sceneID, value: value))
	}

	/// Settings opens on the row that draws `pane`, or for `nil` on the one it was
	/// left on. The request is in place before the window is asked for.
	func openSettings(_ pane: SettingsPane? = nil) {
		settingsRequest.open(pane)
		representation?.environment.openSettings()
	}
}
