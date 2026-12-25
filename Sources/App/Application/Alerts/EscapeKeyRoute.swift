// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** Presses the way out when Escape or Command-period is typed in one window.

 The system answers those keys with the button whose key equivalent is Escape.
 An alert whose way out also holds Return has no such button, so this stands in
 for it, for as long as the alert is up and only in the alert's own window. */
@MainActor
final class EscapeKeyRoute {
	private var monitor: Any?

	/// `press` clicks the button Escape stands for.
	init(window: NSWindow, press: @escaping @MainActor () -> Void) {
		monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
			guard let window, event.window === window, Self.isCancelKey(event) else {
				return event
			}
			press()
			return nil
		}
	}

	func end() {
		if let monitor {
			NSEvent.removeMonitor(monitor)
		}
		monitor = nil
	}

	/// Escape, or Command-period, the other key that means "cancel" on macOS.
	static func isCancelKey(_ event: NSEvent) -> Bool {
		let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
		switch event.charactersIgnoringModifiers {
		case "\u{1b}": return modifiers.subtracting(.function).isEmpty
		case ".": return modifiers == .command
		default: return false
		}
	}
}
