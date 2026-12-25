// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

/** The sidebar's own duties: what it is set up with, what it is told to redraw,
 and what it reports back. Which row is selected, and what happens when that
 changes, is ``MainWindow`` selection work and lives beside the rest of it. */
extension MainWindow {
	func saveSelection() {
		stateStore.saveSelection(itemIdentifier: selectedItem?.uniqueIdentifier)
	}

	/// Opens the item that was open at the last quit. One that is gone, or has
	/// no place in the sidebar any more, gives way to the best choice there is.
	func restoreSelectionDuringSetup() {
		if let identifier = stateStore.loadSelectionItemIdentifier(),
		   let item = sidebar.item(withID: identifier)
		{
			select(item)
		}
		if selectedItem == nil {
			selectBestChoiceDuringSetup()
		}
	}

	/// The first connection that comes up on its own, opened at its first
	/// conversation; failing that, whatever the sidebar's first row is.
	private func selectBestChoiceDuringSetup() {
		if let first = sidebar.sessions.first(where: { $0.config.autoConnect && $0.config.sidebarItemExpanded }) {
			sidebar.select(first.conversationList.first ?? first)
		}
		if selectedItem == nil {
			sidebar.select(sidebar.selectableItems.first)
		}
	}

	/// Restores the selection, and the unsent text, after the application has
	/// loaded its sessions.
	func restoreSessionSelection() {
		restoreSelectionDuringSetup()
		inputDrafts.restore()
		menuController.populateNavigationConversationList()
	}

	/** The sidebar's rows are values derived from the chat session, so every
	 refresh request is the same instruction: rebuild them. */
	func sidebarNeedsRefresh() {
		sidebar.setNeedsRefresh()
	}

	func expandSession(_ session: ServerSession) {
		sidebar.expandItem(session)
	}
}

// MARK: - What the sidebar reports back

extension MainWindow {
	func sidebarItemDoubleClicked() {
		guard let session = selectedSession else { return }
		if let conversation = selectedConversation {
			guard session.isLoggedIn else { return }
			if conversation.isActive {
				if SettingsKeys.Appearance.leaveOnDoubleClick.value {
					session.part(conversation)
				}
			} else if SettingsKeys.Appearance.joinOnDoubleClick.value {
				session.join(conversation)
			}
		} else {
			let policy = MenuServerActionRules(session: session)
			if policy.canDisconnect {
				if SettingsKeys.Appearance.disconnectOnDoubleClick.value {
					session.quit()
				}
			} else if policy.canConnect, SettingsKeys.Appearance.connectOnDoubleClick.value {
				session.connect()
			}
			expandSession(session)
		}
	}
}
