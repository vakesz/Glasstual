// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

// MARK: - ServerSession output

/** The window-side work the IRC layer asks for. Most of it forwards to a method
 that already existed; the seam is what keeps the caller from knowing that. */
extension MainWindow: ServerSessionPresenting {
	func sidebarItemsReplaced() {
		guard let sidebar else { return }

		sidebar.beginUpdates()
		sidebar.setNeedsRefresh()
		sidebar.endUpdates()
		adjustSelection()
	}

	/// The conversation a reply belongs in when the connection has nowhere
	/// better to print it: the one the reader is looking at, and only while
	/// that is on this connection.
	func selectedConversation(on session: ServerSession) -> Conversation? {
		selectedSession === session ? selectedConversation : nil
	}

	func updateDrawingForUserInUserList(_ user: User) {
		guard selectedConversation?.findMember(user.nickname) != nil else { return }
		memberList.invalidatePresentation()
	}

	func assignMemberList(to conversation: Conversation) {
		memberList?.assign(to: conversation)
	}

	func clearContents(of item: ChatItem) {
		if let conversation = item as? Conversation {
			clearContents(of: conversation)
		} else if let session = item as? ServerSession {
			clearContents(of: session)
		}
	}

	func destroyInputHistory(for item: ChatItem) {
		inputHistory.destroy(item)
	}
}
