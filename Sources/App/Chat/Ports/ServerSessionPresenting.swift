// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Where a menu asks Server Properties to open, and what it opens there with.
enum ServerPropertiesDestination {
	case `default`
	case addressBook
	/// A new ignore entry, pre-filled with the hostmask `/ignore` collected.
	case newIgnoreEntry(hostmask: String?)
	/// The address book entry the member-list menu asked to edit.
	case editIgnoreEntry(AddressBookEntry)
}

/** The window-side work the protocol layer asks for: selection, redraws, titles
 and the member list. Implemented by the main window; absent in tests. */
@MainActor
protocol ServerSessionPresenting: AnyObject {
	// MARK: Selection

	var selectedItem: ChatItem? { get }
	var selectedSession: ServerSession? { get }
	var selectedConversation: Conversation? { get }
	func selectedConversation(on session: ServerSession) -> Conversation?
	func select(_ item: ChatItem?)
	func isItemSelected(_ item: ChatItem?) -> Bool
	func isItemVisible(_ item: ChatItem) -> Bool

	var isKeyWindow: Bool { get }
	var isMainWindow: Bool { get }

	// MARK: Sidebar

	/// The sidebar's rows are derived from the chat session, so every such
	/// request is the same instruction: rebuild them.
	func sidebarNeedsRefresh()
	/// Reloads a session and its children in place, keeping the selection.
	func sidebarItemsReplaced()

	// MARK: Titles and chrome

	func updateTitle(for item: ChatItem)
	func updateTitle()
	func updateDrawingForUserInUserList(_ user: User)

	// MARK: Member list

	func assignMemberList(to conversation: Conversation)
	func updateMemberListVisibilityForSelection()

	// MARK: Views

	func clearContents(of item: ChatItem)
	func destroyInputHistory(for item: ChatItem)
}
