// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Server-list rows")
struct SidebarRowTests {
	private func channel(
		kind: ConversationRow.Kind = .channel,
		unread: Int = 0,
		highlights: Int = 0,
		showsUnreadCount: Bool = true
	) -> ConversationRow {
		ConversationRow(
			id: "id",
			title: "#glasstual",
			kind: kind,
			isActive: true,
			hasJoinError: false,
			unreadCount: unread,
			showsUnreadCount: showsUnreadCount,
			highlightCount: highlights,
			unreadBadgeTint: nil
		)
	}

	@Test("A channel is emphasised only when the nickname was said")
	func channelEmphasis() {
		#expect(channel(unread: 12).isEmphasized == false)
		#expect(channel(unread: 12, highlights: 1).isEmphasized)
	}

	@Test("A conversation with one person is emphasised by anything unread")
	func directConversationEmphasis() {
		#expect(channel(kind: .direct, unread: 1).isEmphasized)
		#expect(channel(kind: .directChat, unread: 1).isEmphasized)
		#expect(channel(kind: .direct).isEmphasized == false)
		#expect(channel(kind: .console, unread: 5).isEmphasized == false)
	}

	@Test("The unread badge needs both a count and the channel's consent")
	func unreadBadge() {
		#expect(channel(unread: 3).showsUnreadBadge)
		#expect(channel(unread: 0).showsUnreadBadge == false)
		#expect(channel(unread: 3, showsUnreadCount: false).showsUnreadBadge == false)
	}

	@Test("Unread counts are plain text; a count addressed to the reader is a badge")
	func countPresentation() {
		#expect(channel().countPresentation == .none)
		#expect(channel(unread: 3).countPresentation == .plain(3))
		#expect(channel(unread: 3, showsUnreadCount: false).countPresentation == .none)
		#expect(channel(unread: 3, highlights: 1).countPresentation == .badge(3))
		#expect(channel(kind: .direct, unread: 2).countPresentation == .badge(2))
		#expect(channel(kind: .console, unread: 5).countPresentation == .plain(5))
	}

	@Test("A mention is badged even when the channel's count is turned off")
	func mentionOverridesHiddenCount() {
		#expect(channel(unread: 9, highlights: 2, showsUnreadCount: false).countPresentation == .badge(2))
		#expect(channel(kind: .direct, unread: 4, showsUnreadCount: false).countPresentation == .none)
	}

	@Test("A name is set as unread only beside a count it shows")
	func unreadTitle() {
		#expect(channel(unread: 3).drawsTitleAsUnread)
		#expect(channel(unread: 3, showsUnreadCount: false).drawsTitleAsUnread == false)
		#expect(channel().drawsTitleAsUnread == false)
	}

	@MainActor
	@Test("A muted row says so, and until when")
	func mutedRow() {
		var row = channel()
		#expect(row.muteDescription == nil)
		row.mute = .untilTurnedOff
		#expect(row.muteDescription == String(localized: .Sidebar.muted))
		let end = Date.now.addingTimeInterval(3600)
		row.mute = .until(end)
		#expect(row.muteDescription == String(localized: .Sidebar.mutedUntil(DateFormatting.upcoming(end))))
		// Being mentioned is still shown on a muted row.
		#expect(channel(unread: 2, highlights: 1).countPresentation == .badge(2))
	}
}
