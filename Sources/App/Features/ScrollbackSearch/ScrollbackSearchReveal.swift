// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/// Where a match is shown. Kept apart from the model, which needs neither the
/// chat session nor the window.
@MainActor
enum ScrollbackSearchReveal {
	/// Selects the conversation a match belongs to and shows its line, loading
	/// the stored lines around it when they are not on screen.
	static func show(
		_ hit: ScrollbackSearchHit, of chatSession: ChatSession?, in mainWindow: MainWindow?
	) async -> Bool {
		guard let mainWindow, let item = chatSession?.findItem(withId: hit.viewIdentifier) else { return false }
		mainWindow.select(item)
		if mainWindow.isVisible == false {
			mainWindow.makeKeyAndOrderFront(nil)
		}
		guard let controller = item.transcriptController else { return false }
		return await controller.history.window.show(around: hit)
	}
}

@MainActor
extension ScrollbackSearchTargets {
	/// Every conversation of `chatSession` that keeps stored history, and the
	/// selection of `mainWindow`. The server console and direct chats are left
	/// out: neither replays stored lines.
	static func current(of chatSession: ChatSession?, in mainWindow: MainWindow?) -> Self {
		guard let chatSession else { return .empty }
		var targets = Self()
		for session in chatSession.sessions {
			for conversation in session.conversationList where conversation.isConsole == false
				&& conversation.isDirectChat == false
			{
				targets.entries.append(ScrollbackSearchTarget(
					viewIdentifier: conversation.uniqueIdentifier,
					title: conversation.name,
					serverIdentifier: session.uniqueIdentifier,
					serverName: session.networkNameAlt
				))
			}
		}
		targets.selectedViewIdentifier = mainWindow?.selectedConversation?.uniqueIdentifier
		targets.selectedServerIdentifier = mainWindow?.selectedSession?.uniqueIdentifier
		return targets
	}
}
