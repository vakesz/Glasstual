// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@Suite("Reaction popover")
struct ReactionPopoverTests {
	@Test("The picker sends one complete grapheme")
	func pickerUsesOneCompleteGrapheme() {
		#expect(ReactionInput.emoji(from: "  👨‍👩‍👧‍👦 trailing") == "👨‍👩‍👧‍👦")
	}

	@Test("Whitespace does not enable the send action")
	func whitespaceIsNotAReaction() {
		#expect(ReactionInput.emoji(from: " \n\t ") == nil)
	}

	@Test("A picker that finishes closing late does not clear the one that replaced it")
	@MainActor
	func lateCloseKeepsTheReplacement() {
		let session = ServerSession(config: ServerConfig())
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		let controller = TranscriptController(item: session, in: window, settings: AppServices.transcriptSettings)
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
}
