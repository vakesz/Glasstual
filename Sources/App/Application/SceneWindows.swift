// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import SwiftUI

/** The open window of every scene, by scene id and the value it shows.

 In scenes an AppKit application hosts, `openWindow` makes a new window for a
 value that has one, and `dismissWindow` leaves a window opened with a value
 where it is. Each scene's root therefore reports the window it is in, and
 ``ApplicationScenes`` asks here first. */
@MainActor
final class SceneWindows: NSObject {
	struct Key: Hashable {
		let sceneID: String
		/// What tells the windows of one scene apart; `nil` where it has only one.
		let value: String?
	}

	private struct Entry {
		weak var window: NSWindow?
	}

	private var entries: [Key: Entry] = [:]

	func register(_ window: NSWindow, for key: Key) {
		guard entries[key]?.window !== window else { return }
		entries[key] = Entry(window: window)
		let center = NotificationCenter.default
		center.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
		center.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window)
	}

	/// Brings the window for `key` forward, out of the Dock if it was minimized.
	/// Reports whether there was one.
	func bringForward(_ key: Key) -> Bool {
		guard let window = entries[key]?.window else { return false }
		if window.isMiniaturized {
			window.deminiaturize(nil)
		}
		window.makeKeyAndOrderFront(nil)
		return true
	}

	/// Closes the window for `key` without asking whether it may close.
	func close(_ key: Key) {
		entries[key]?.window?.close()
	}

	@objc private func windowWillClose(_ notification: Notification) {
		guard let window = notification.object as? NSWindow else { return }
		entries = entries.filter { $0.value.window != nil && $0.value.window !== window }
		NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
	}
}

extension EnvironmentValues {
	@Entry var sceneWindows: SceneWindows?
}

extension View {
	/// Makes the window this root is in the one `sceneID` has open for `value`.
	func isSceneWindow(_ sceneID: String, value: String? = nil) -> some View {
		background(SceneWindowAnchor(key: SceneWindows.Key(sceneID: sceneID, value: value)))
	}
}

private struct SceneWindowAnchor: NSViewRepresentable {
	let key: SceneWindows.Key

	func makeNSView(context: Context) -> SceneWindowAnchorView {
		let view = SceneWindowAnchorView()
		view.setAccessibilityElement(false)
		updateNSView(view, context: context)
		return view
	}

	func updateNSView(_ view: SceneWindowAnchorView, context: Context) {
		view.windows = context.environment.sceneWindows
		view.key = key
		view.report()
	}
}

private final class SceneWindowAnchorView: NSView {
	weak var windows: SceneWindows?
	var key: SceneWindows.Key?

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		report()
	}

	override func hitTest(_: NSPoint) -> NSView? {
		nil
	}

	func report() {
		guard let window, let key else { return }
		windows?.register(window, for: key)
	}
}
