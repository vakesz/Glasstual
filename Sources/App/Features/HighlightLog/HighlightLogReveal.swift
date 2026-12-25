// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// Where the main window is asked to show a logged highlight.
@MainActor
enum HighlightLogReveal {
	/// Shows the highlight in the live application.
	static func show(_ highlight: HighlightRecord) async -> Bool {
		guard let mainWindow = AppServices.delegate?.mainWindow else { return false }
		return await show(highlight, of: AppServices.chatSession, in: mainWindow)
	}

	/** Selects the conversation the highlight was logged in and shows its line.

	 The conversation may not have been on screen yet, so its transcript is
	 made and its history read before the line is looked for. A line that is no
	 longer drawn is looked up by the identifier the server gave its message,
	 in the stored history or on the server. */
	static func show(_ highlight: HighlightRecord, of chatSession: ChatSession?, in mainWindow: MainWindow) async -> Bool {
		guard let conversation = chatSession?.findConversation(
			withId: highlight.conversationId,
			onSessionWithId: highlight.sessionId
		) else { return false }

		mainWindow.select(conversation)
		if mainWindow.isVisible == false {
			mainWindow.makeKeyAndOrderFront(nil)
		}
		guard let controller = conversation.transcriptController else { return false }
		controller.ensureBackingView()
		await controller.settleInitialHistory()

		var isDisplayed = false
		controller.jump(toLine: highlight.lineNumber) { isDisplayed = $0 }
		if isDisplayed {
			return true
		}
		guard let identifier = highlight.lineLogged.messageIdentifier else { return false }
		return await controller.revealMessage(identifier: identifier) == .shown
	}
}
