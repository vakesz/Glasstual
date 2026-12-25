// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("Reaction popover")
struct ReactionPopoverTests {
	@Test("A picker that finishes closing late does not clear the one that replaced it")
	@MainActor
	func lateCloseKeepsTheReplacement() {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		let controller = TranscriptController(item: session, in: window)
		let view = controller.ensureBackingView()
		let first = ReactionPopover()
		let second = ReactionPopover()
		view.holdReactionPicker(first)
		view.holdReactionPicker(second)

		first.onClose?()
		#expect(view.reactionPicker === second)

		second.onClose?()
		#expect(view.reactionPicker == nil)
	}

	@Test("A typed emoji is taken whole, and only the first of several", arguments: [
		("👍", "👍"), (" ❤️ ", "❤️"), ("👍👎", "👍"), ("✌🏽", "✌🏽"), ("🇭🇺", "🇭🇺"), ("👩‍💻 at work", "👩‍💻"), ("1️⃣", "1️⃣"),
	])
	func emojiIsAccepted(input: String, expected: String) {
		#expect(ReactionInput.emoji(from: input) == expected)
	}

	@Test("Text is not a reaction the reader can type", arguments: [
		"", "  ", "a", "ok 👍", "1", "#", "©", "é", "+1", "a🏽",
	])
	func textIsRefused(input: String) {
		#expect(ReactionInput.emoji(from: input) == nil)
	}
}
