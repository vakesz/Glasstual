// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// Where the main window is asked to show a kept mention.
@MainActor
enum MentionReveal {
	/// The conversation a mention was in. One that was closed and opened again
	/// is found by its name.
	static func conversation(of mention: MentionRecord, in chatSession: ChatSession?) -> Conversation? {
		guard let session = chatSession?.findSession(withId: mention.serverIdentifier) else { return nil }
		return session.conversationList.first { $0.uniqueIdentifier == mention.conversationIdentifier }
			?? session.findConversation(mention.conversationName)
	}

	/** Selects the conversation the mention was in and shows its message.

	 The conversation may not have been on screen yet, so its transcript is made
	 and its history read before the message is looked for. A message that is not
	 drawn is looked up in the stored history by its line, and then by the
	 identifier the server gave it, which the server may still have. */
	static func show(
		_ mention: MentionRecord, of chatSession: ChatSession?, in mainWindow: MainWindow?
	) async -> MentionRevealOutcome {
		guard let mainWindow, let conversation = conversation(of: mention, in: chatSession) else {
			return .conversationMissing
		}

		mainWindow.select(conversation)
		if mainWindow.isVisible == false {
			mainWindow.makeKeyAndOrderFront(nil)
		}
		guard let controller = conversation.transcriptController else { return .messageMissing }
		controller.ensureBackingView()
		await controller.history.settleInitialLoad()

		var isDisplayed = false
		controller.jump(toLine: mention.lineIdentifier) { isDisplayed = $0 }
		if isDisplayed {
			return .shown
		}
		if let hit = await storedLine(of: mention, in: conversation, scrollback: controller.scrollback),
		   await controller.history.window.show(around: hit)
		{
			return .shown
		}
		guard let identifier = mention.messageIdentifier else { return .messageMissing }
		return await controller.revealMessage(identifier: identifier) == .shown ? .shown : .messageMissing
	}

	/// The stored line of a mention: what its sender said around that time,
	/// picked by the line's identifier.
	private static func storedLine(
		of mention: MentionRecord, in conversation: Conversation, scrollback: Scrollback
	) async -> ScrollbackSearchHit? {
		let query = ScrollbackSearchQuery(
			sender: mention.nickname,
			viewIdentifiers: [conversation.uniqueIdentifier],
			from: mention.date.addingTimeInterval(-1),
			through: mention.date.addingTimeInterval(1)
		)
		guard query.isSearchable, case let .results(hits, _) = await scrollback.search(query) else { return nil }
		return hits.first { $0.lineIdentifier == mention.lineIdentifier }
	}
}
