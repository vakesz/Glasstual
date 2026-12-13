// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

enum ApplicationSceneID {
	static let addressBook = "address-book"
	static let channelMaskList = "channel-ban-list"
	static let channelSpotlight = "channel-spotlight"
	static let fileTransfers = "file-transfers"
	static let onboarding = "onboarding"
	static let scrollbackSearch = "scrollback-search"
	static let serverChannelList = "server-channel-list"
	static let serverProperties = "server-properties"
	static let highlightLog = "highlight-log"
	static let transcriptLogViewer = "transcript-log-viewer"
}

/** Stable identity for a window group that presents one logical window.

 `Window` scenes currently fail to open through an AppKit-hosted scene
 representation. A value-keyed group keeps the working presentation path
 without allowing repeated commands to create duplicate windows. */
enum SingletonSceneValue: String, Codable, Hashable {
	case instance
}

/** What one keyed scene has open, one session per window.

 Every such scene wants the same three things: the session a window already has,
 a new one where there is none, and the session back when the window goes so the
 caller can close it. Each of them used to spell all three out. The feature whose
 windows these are owns the box; a feature with a single window keeps that
 session itself. */
struct SceneSessions<Key: Hashable, Session> {
	private var sessions: [Key: Session] = [:]

	/// The session `key` has open, or nil when no window is showing one.
	subscript(key: Key) -> Session? {
		sessions[key]
	}

	/// The session `key` already has, or a new one put in its place.
	mutating func open(_ key: Key, making make: () -> Session) -> Session {
		if let existing = sessions[key] {
			return existing
		}

		let created = make()
		sessions[key] = created

		return created
	}

	/// Forgets `key`'s session and hands it back, so the caller can close it.
	@discardableResult
	mutating func close(_ key: Key) -> Session? {
		sessions.removeValue(forKey: key)
	}
}

/** One keyed window group, spelled once.

 Every per-connection window wants the same moves: open its window, making a
 session where there is none; look one up without making one; make one on the
 spot for a window the system is restoring; close it because its connection
 went; and forget it because the window went. What a session is made from, how a
 restored window finds its connection, and what forgetting a session does are
 the only differences between the groups, so those three are handed in.

 `open`, `close` and `didClose` are the whole move. `session`, `show` and
 `dismiss` are the halves, for façades that must do something between the
 bookkeeping and the scene: refresh a channel list before its window appears,
 begin an edit request, or dismiss whether or not anything was open. `close`
 forgets before it dismisses, and only dismisses a window that was open;
 `didClose` forgets and runs `onClose`, and never dismisses, because the window
 already went.

 A class, deliberately: opening a window can synchronously re-enter this
 group while `open` is still on the stack -- SwiftUI builds the window's
 root view in `show`, and the root asks `visible`/`restore` for its session.
 As a struct those overlapping accesses are a fatal access conflict; the
 per-feature shells this replaced were classes for the same reason. */
@MainActor
final class KeyedWindowSessions<Session> {
	private let scenes: ApplicationScenes
	private let sceneID: String
	private let makeRestored: @MainActor (ServerSession) -> Session
	private let restoreLookup: @MainActor (String) -> ServerSession?
	private let onClose: @MainActor (Session) -> Void
	private var sessions = SceneSessions<String, Session>()

	init(
		scenes: ApplicationScenes,
		sceneID: String,
		makeRestored: @escaping @MainActor (ServerSession) -> Session,
		restore: @escaping @MainActor (String) -> ServerSession? = { _ in nil },
		onClose: @escaping @MainActor (Session) -> Void = { _ in }
	) {
		self.scenes = scenes
		self.sceneID = sceneID
		self.makeRestored = makeRestored
		restoreLookup = restore
		self.onClose = onClose
	}

	/// The session `key` has open, or nil when no window is showing one.
	/// A lookup never makes one.
	func visible(key: String) -> Session? {
		sessions[key]
	}

	/// The session `key` already has, or a new one put in its place. No scene
	/// yet: the caller may still have work to do first.
	@discardableResult
	func session(key: String, making make: @escaping () -> Session) -> Session {
		sessions.open(key, making: make)
	}

	/// Opens the window for `key`, or brings it forward when it is already up.
	@discardableResult
	func open(key: String, making make: @escaping () -> Session) -> Session {
		let session = session(key: key, making: make)
		show(key: key)
		return session
	}

	/// What the window for `key` shows, made on the spot for a window the
	/// system is opening on its own.
	func restore(key: String) -> Session? {
		if let existing = sessions[key] {
			return existing
		}
		guard let restoredSession = restoreLookup(key) else { return nil }
		return sessions.open(key) { makeRestored(restoredSession) }
	}

	/// Sends the scene-opening command for `key` and nothing else.
	func show(key: String) {
		scenes.open(sceneID, value: key)
	}

	/// Sends the dismissal for `key` and nothing else.
	func dismiss(key: String) {
		scenes.dismiss(sceneID, value: key)
	}

	/// Closes `key`'s window because its connection went: forgets the session,
	/// then dismisses. Nothing dismisses when nothing was open.
	func close(key: String) {
		guard sessions[key] != nil else { return }
		didClose(key: key)
		dismiss(key: key)
	}

	/// The window has gone, so the session it was showing goes with it.
	@discardableResult
	func didClose(key: String) -> Session? {
		guard let session = sessions.close(key) else { return nil }
		onClose(session)
		return session
	}
}

/** Every scene the application declares.

 Each feature's scene is handed the window sessions that feature owns, so the
 shell installs and opens windows without knowing what any of them is showing. */
private struct ApplicationSceneGraph: Scene {
	let settingsRequest: SettingsSceneRequest

	var body: some Scene {
		AddressBookScene(windows: AppServices.addressBooks)
		ChannelMaskListScene(window: AppServices.channelMaskList)
		ChannelSpotlightScene(window: AppServices.channelSpotlight)
		FileTransferListScene(center: AppServices.fileTransfers)
		OnboardingScene()
		ScrollbackSearchScene(window: AppServices.scrollbackSearch)
		ServerChannelListScene(windows: AppServices.serverChannelLists)
		ServerPropertiesScene(windows: AppServices.serverProperties)
		HighlightLogScene(windows: AppServices.highlightLogs)
		TranscriptLogViewerScene(window: AppServices.transcriptLogViewer)
		SettingsScene(request: settingsRequest)
	}
}

/** Installs SwiftUI scenes while the process lifecycle is still hosted by the
 existing application delegate, and opens and dismisses them by scene id.

 Scene registration is the migration seam: each window can move to SwiftUI
 without creating a second application root. What a window is showing belongs to
 the feature that owns its session, which is why nothing here names one. */
@MainActor
final class ApplicationScenes {
	private let settingsRequest = SettingsSceneRequest()

	/** One represented scene graph keeps registration and presentation in one
	 environment instead of building the same AppKit bridge for every feature. */
	private lazy var representation: NSHostingSceneRepresentation<ApplicationSceneGraph> =
		.init { [settingsRequest] in
			ApplicationSceneGraph(settingsRequest: settingsRequest)
		}

	private var isInstalled = false

	func install(in application: NSApplication) {
		guard isInstalled == false else { return }
		isInstalled = true
		application.addSceneRepresentation(representation)
	}

	func open(_ sceneID: String) {
		representation.environment.openWindow(id: sceneID)
	}

	/// Opens the window a keyed scene shows for `value`, or brings that window
	/// forward when it is already up.
	func open(_ sceneID: String, value: some Codable & Hashable) {
		representation.environment.openWindow(id: sceneID, value: value)
	}

	func dismiss(_ sceneID: String) {
		representation.environment.dismissWindow(id: sceneID)
	}

	func dismiss(_ sceneID: String, value: some Codable & Hashable) {
		representation.environment.dismissWindow(id: sceneID, value: value)
	}

	/// Settings opens on the row the caller names, so the request is in place
	/// before the window is asked for.
	func openSettings(_ selection: SettingsSceneSelection = .default) {
		settingsRequest.open(selection)
		representation.environment.openSettings()
	}
}
