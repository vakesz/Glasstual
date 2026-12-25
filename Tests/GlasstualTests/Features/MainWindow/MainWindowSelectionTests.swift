// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

@MainActor
@Suite("Main window selection", .serialized)
struct MainWindowSelectionTests {
	private final class Reports {
		var changes: [(from: ChatItem?, to: ChatItem?)] = []
	}

	private let selection = MainWindowSelection()
	private let reports = Reports()
	private let first = Conversation(config: ConversationConfig(name: "#first"))
	private let second = Conversation(config: ConversationConfig(name: "#second"))
	private let third = Conversation(config: ConversationConfig(name: "#third"))

	init() {
		selection.onChange = { [reports] in reports.changes.append((from: $0, to: $1)) }
	}

	@Test("Each choice is reported once, and choosing the open item reports nothing")
	func choicesAreReportedOnce() throws {
		selection.choose(first)
		selection.choose(first)
		selection.choose(second)

		#expect(reports.changes.count == 2)
		let last = try #require(reports.changes.last)
		#expect(last.from === first)
		#expect(last.to === second)
		#expect(selection.previousItemIdentifier == first.uniqueIdentifier)
	}

	@Test("Adopting an item reports nothing")
	func adoptionIsSilent() {
		selection.adopt(first)
		#expect(selection.item === first)
		#expect(reports.changes.isEmpty)
	}

	@Test("The replacement is the next item that stays, or the last one before")
	func replacementIsTheNearestRemainingItem() {
		let items: [ChatItem] = [first, second, third]
		func replacement(atRow row: Int, excluding: [ChatItem]) -> ChatItem? {
			MainWindowSelection.replacement(atRow: row, in: items, excluding: Set(excluding.map(ObjectIdentifier.init)))
		}
		#expect(replacement(atRow: 1, excluding: [second]) === third)
		#expect(replacement(atRow: 2, excluding: [third]) === second)
		#expect(replacement(atRow: 1, excluding: [second, third]) === first)
		#expect(replacement(atRow: 0, excluding: items) == nil)
	}

	@Test("Removing the open conversation moves the window straight to its replacement")
	func removalReportsOneChange() throws {
		let session = TestServerSession()
		for conversation in [first, second] {
			conversation.associatedSession = session
		}
		session.conversationList = [first, second]
		let chat = ChatSession()
		chat.sessions = [session]
		let window = MainWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		defer { window.close() }
		window.sidebar.chatSessionSource = { chat }
		window.sidebar.rebuildNow()
		window.select(first)

		let report = window.selection.onChange
		window.selection.onChange = { [reports] in
			reports.changes.append((from: $0, to: $1))
			report($0, $1)
		}
		window.deselect(first)
		session.conversationList = [second]
		window.sidebar.itemWasRemoved(first)
		window.adjustSelection()

		#expect(reports.changes.count == 1)
		let change = try #require(reports.changes.first)
		#expect(change.from === first)
		#expect(change.to === second)
		#expect(window.selectedItem === second)
		#expect(session.lastSelectedConversation === second)
	}
}
