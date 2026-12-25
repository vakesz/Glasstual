// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Replies in the message field")
struct InputReplyTests {
	private let window: MainWindow
	private let field: InputField

	init() throws {
		window = MainWindow(
			contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: [.titled], backing: .buffered, defer: false
		)
		window.isReleasedWhenClosed = false
		let inputBar = try #require(window.inputContentView)
		inputBar.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
		window.contentView?.addSubview(inputBar)
		field = try #require(window.inputTextField)
	}

	@Test("Escape ends a private reply and its prompt, whether or not it quotes a message", arguments: [nil, "message-1"])
	func escapeEndsAPrivateReply(messageIdentifier: String?) {
		defer { window.close() }
		field.beginPrivateReply(to: "Alice", messageIdentifier: messageIdentifier, excerpt: nil)
		#expect(field.drawnPlaceholderText == String(localized: .MainWindow.messagePrivatelyPlaceholder("Alice")))

		#expect(field.textView(field, doCommandBy: #selector(NSResponder.cancelOperation(_:))))

		#expect(field.reply == nil)
		#expect(field.drawnPlaceholderText == String(localized: .MainWindow.sendMessage))
	}

	@Test("Cancelling from the banner, or replying in public instead, takes the recipient's name out of the prompt")
	func thePromptFollowsTheReply() {
		defer { window.close() }
		field.beginPrivateReply(to: "Alice", messageIdentifier: "message-1", excerpt: "Hello")
		field.cancelReply()
		#expect(field.drawnPlaceholderText == String(localized: .MainWindow.sendMessage))

		field.beginPrivateReply(to: "Alice", messageIdentifier: "message-1", excerpt: "Hello")
		field.beginReply(toMessageIdentifier: "message-1", nickname: "Alice", excerpt: "Hello")
		#expect(field.reply?.privateRecipient == nil)
		#expect(field.drawnPlaceholderText == String(localized: .MainWindow.sendMessage))
	}

	@Test("A reply that quotes no message still reserves room for its banner")
	func replyWithoutAMessageReservesTheInset() {
		defer { window.close() }
		#expect(InputBarLayout.accessoryHeight(for: field.accessoryModel) == 0)
		field.beginPrivateReply(to: "Alice", messageIdentifier: nil, excerpt: nil)
		#expect(InputBarLayout.accessoryHeight(for: field.accessoryModel) >= InputBarLayout.replyBannerHeight)
	}
}
