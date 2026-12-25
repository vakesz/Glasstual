// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Lines for a transcript controller, and a window to show them in.
@MainActor
protocol TranscriptControllerFixture {}

extension TranscriptControllerFixture {
	func line(_ body: String, date: TimeInterval = 100) -> ChatLine {
		var line = ChatLine()
		line.messageBody = body
		line.lineType = .privateMessage
		line.nickname = "alice"
		line.receivedAt = Date(timeIntervalSince1970: date)
		line.serverTimestamp = line.receivedAt
		line.messageIdentifier = UUID().uuidString
		return line
	}

	/** The controller refers to its window weakly, as it does to its session, so
	 a test keeps both in scope for as long as the controller is in use. A window
	 passed as a temporary was gone by the time an `await` returned, and the view
	 the test then made never loaded its history. */
	func window() -> MainWindow {
		MainWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
		           styleMask: .borderless, backing: .buffered, defer: false)
	}
}
