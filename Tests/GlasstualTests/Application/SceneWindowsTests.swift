// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Scene windows")
struct SceneWindowsTests {
	private let windows = SceneWindows()

	private func window() -> NSWindow {
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable],
			backing: .buffered, defer: true
		)
		window.isReleasedWhenClosed = false
		return window
	}

	@Test("A scene's window is found by the value it shows, until it closes")
	func windowIsFoundUntilItCloses() {
		let first = SceneWindows.Key(sceneID: "properties", value: "a")
		let second = SceneWindows.Key(sceneID: "properties", value: "b")
		let window = window()
		windows.register(window, for: first)
		windows.register(window, for: first)

		#expect(windows.bringForward(second) == false)
		#expect(windows.bringForward(first))
		#expect(window.isVisible)

		window.close()
		#expect(windows.bringForward(first) == false)
	}

	@Test("Closing a scene's window leaves the scene's other windows open")
	func closingOneLeavesTheOthers() {
		let keys = ["a", "b"].map { SceneWindows.Key(sceneID: "properties", value: $0) }
		let opened = keys.map { key in
			let window = window()
			windows.register(window, for: key)
			window.orderFront(nil)
			return window
		}
		defer { opened[1].close() }

		windows.close(keys[0])

		#expect(opened.map(\.isVisible) == [false, true])
		#expect(windows.bringForward(keys[0]) == false)
	}
}
