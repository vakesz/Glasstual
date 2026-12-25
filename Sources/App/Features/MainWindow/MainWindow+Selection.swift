// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

/** What the window has selected, and everything that moves the selection.

 One file for the whole of it: which item is open, what that means to the rest
 of the window, and what happens when an item is chosen, closed or taken away.
 ``MainWindowSelection`` holds the item; everything here reads it or asks it to
 choose. */
extension MainWindow {
	var selectedItem: ChatItem? {
		selection.item
	}

	var selectedSession: ServerSession? {
		selectedItem?.associatedSession
	}

	var selectedConversation: Conversation? {
		guard let selectedItem, selectedItem.isSession == false else { return nil }
		return selectedItem as? Conversation
	}

	var selectedViewController: TranscriptController? {
		if let controller = selectedConversation?.transcriptController {
			return controller
		}
		return selectedSession?.transcriptController
	}

	func isItemVisible(_ item: ChatItem) -> Bool {
		isItemSelected(item)
	}

	func isItemSelected(_ item: ChatItem?) -> Bool {
		item != nil && selectedItem === item
	}

	// MARK: - Moving the selection

	/// Opens something else when the open item has left the sidebar. One that is
	/// still listed stays as it is, its server's disclosure included.
	func adjustSelection() {
		guard sidebar.row(forItem: selectedItem) < 0 else { return }
		selectReplacement(excluding: [])
	}

	func selectPreviousItem() {
		guard let identifier = selection.previousItemIdentifier,
		      let previous = sidebar.item(withID: identifier) else { return }
		select(previous)
	}

	/** Opens `item`, disclosing the servers it is listed under.

	 A conversation of a hidden bouncer account has no row to disclose and opens
	 without one. */
	func select(_ item: ChatItem?) {
		guard let item else {
			selectReplacement(excluding: [])
			return
		}
		sidebar.reveal(item)
		let isListed = sidebar.row(forItem: item) >= 0
		let isOpenableWithoutRow = item.isSession == false && sidebar.item(withID: item.uniqueIdentifier) === item
		guard isListed || isOpenableWithoutRow else { return }
		selection.choose(item)
	}

	func deselect(_ item: ChatItem) {
		guard selectedItem === item else { return }
		selectReplacement(excluding: [ObjectIdentifier(item)])
	}

	func deselectGroup(_ item: ChatItem) {
		guard item.isSession, let session = item.associatedSession,
		      selectedItem?.associatedSession === session
		else { return }
		selectReplacement(excluding: Set(([session] as [ChatItem] + session.conversationList).map(ObjectIdentifier.init)))
	}

	/// Moves the selection off the rows that are going away.
	private func selectReplacement(excluding excluded: Set<ObjectIdentifier>) {
		selection.choose(MainWindowSelection.replacement(
			atRow: max(sidebar.selectedRow, 0), in: sidebar.selectableItems, excluding: excluded
		))
	}

	// MARK: - What a changed selection changes

	/// Brings the rest of the window to the item now open. The order is part of
	/// the contract: each step may read what the ones before it settled.
	func selectionDidChange(from changedFrom: ChatItem?, to changedTo: ChatItem?) {
		promptRegistry.discardTypedSecrets()
		columnModel.transcript = changedTo?.transcriptController?.ensureBackingView()
		changedTo?.transcriptController?.notifyDidBecomeVisible()
		/* The old conversation hears that typing stopped before the field is
		 refilled for the new one, in the same turn. A later notification found
		 the new conversation already recorded as the one being typed in. */
		inputTextField.typingNotice.finish(unlessIn: selectedConversation)
		inputDrafts.putAwayReply(in: changedFrom?.uniqueIdentifier)
		changedFrom?.resetState()

		guard let changedTo else {
			memberList.assign(to: nil)
			updateMemberListVisibilityForSelection()
			updateTitle()
			return
		}

		changedTo.resetState()
		noteItemWasViewed(changedTo)
		memberList.assign(to: changedTo.isChannel ? changedTo as? Conversation : nil)
		if SettingsKeys.Input.focusTextViewOnSelectionChange.value,
		   NSWorkspace.shared.isVoiceOverEnabled == false
		{
			inputTextField.focus()
		}
		inputHistory.moveFocus(to: changedTo)
		inputDrafts.bringBack(to: changedTo.uniqueIdentifier)
		inputTextField.resetSpellingIgnores()
		updateMemberListVisibilityForSelection()
		selectedSession?.lastSelectedConversation = selectedConversation
		MainWindowSelectionChanged(subject: self).post()
		DockIcon.updateDockIcon(for: chatSession)
		updateTitle()
	}
}
