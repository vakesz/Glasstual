// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// A transcript view on its own, and lines to put in it.
@MainActor
protocol TranscriptViewFixture {}

extension TranscriptViewFixture {
	func makeTranscriptView(bufferLimit: Int = 1000) -> TranscriptView {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
			styleMask: .borderless,
			backing: .buffered,
			defer: false
		)
		let controller = TranscriptController(item: session, in: window)
		let transcriptView = controller.ensureBackingView()
		transcriptView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
		window.contentView = transcriptView
		transcriptView.setBufferLimit(bufferLimit)
		return transcriptView
	}

	func transcriptLine(_ text: String) -> TranscriptRow {
		TranscriptRow(
			lineNumber: text,
			receivedAt: TranscriptViewFixtureClock.receivedAt,
			nickname: "alice",
			memberType: .normal,
			lineType: .privateMessage,
			messageIdentifier: "id-\(text)",
			replyToMessageIdentifier: nil,
			deliveryState: .none,
			deliveryFailureReason: nil,
			reactions: [:],
			markers: [],
			body: TranscriptBody(plainText: text, runs: [TranscriptTextRun(text: text)])
		)
	}

	func message(_ index: Int) -> TranscriptRow {
		transcriptLine("message \(index)")
	}

	func textView(of transcriptView: TranscriptView) throws -> NSTextView {
		transcriptView.textView
	}

	func document(of transcriptView: TranscriptView) throws -> String {
		try textView(of: transcriptView).string
	}
}

/** One stamp for every fixture line. Asking `Date()` per line made the
 comparisons flaky: a run that crossed a second between building the view's
 lines and the expected ones drew two different timestamps. */
@MainActor
private enum TranscriptViewFixtureClock {
	static let receivedAt = Date()
}
