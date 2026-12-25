// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// The moves a hierarchy allows, asked of the tree alone.
@MainActor
@Suite("Sidebar reordering")
struct SidebarReorderingTests {
	private struct Fixture {
		let session = ServerSession(config: ServerConfig())
		let other = ServerSession(config: ServerConfig())
		let chat = ChatSession()
		let tree = SidebarOutlineTree()

		init(channels: [String] = [], people: [String] = []) {
			session.conversationList = channels.map { Conversation(config: ConversationConfig(name: $0)) }
				+ people.map { Conversation(config: ConversationConfig(name: $0, type: .direct)) }
			for conversation in session.conversationList {
				conversation.associatedSession = session
			}
			session.sidebarItemIsExpanded = true
			chat.sessions = [session, other]
			let chat = chat
			let model = Sidebar()
			model.chatSessionSource = { chat }
			model.filterText = ""
			tree.apply(SidebarOutlineSnapshot(model: model))
		}

		func conversation(_ index: Int) -> SidebarNodeID {
			.conversation(session.conversationList[index].uniqueIdentifier)
		}
	}

	@Test("Moving past a neighbour names the row to go before, or the end of the list")
	func adjacentMoves() {
		let fixture = Fixture(channels: ["#a", "#b", "#c"])
		let parent = fixture.session.uniqueIdentifier
		let first = fixture.conversation(0)
		let middle = fixture.conversation(1)
		let last = fixture.conversation(2)

		#expect(fixture.tree.adjacentMove(first, upward: true) == nil)
		#expect(fixture.tree.adjacentMove(last, upward: false) == nil)
		#expect(fixture.tree.adjacentMove(middle, upward: true)
			== SidebarOutlineMove(identity: middle, parent: parent, before: first.itemIdentifier))
		#expect(fixture.tree.adjacentMove(first, upward: false)
			== SidebarOutlineMove(identity: first, parent: parent, before: last.itemIdentifier))
		#expect(fixture.tree.adjacentMove(middle, upward: false)
			== SidebarOutlineMove(identity: middle, parent: parent, before: nil))
	}

	@Test("A channel and a one-to-one conversation do not trade places")
	func kindsStayApart() {
		let fixture = Fixture(channels: ["#a"], people: ["alice"])

		#expect(fixture.tree.adjacentMove(fixture.conversation(0), upward: false) == nil)
		#expect(fixture.tree.adjacentMove(fixture.conversation(1), upward: true) == nil)
	}

	@Test("A connection moves among connections, and nothing leaves its parent")
	func parentsAreKept() {
		let fixture = Fixture(channels: ["#a", "#b"])
		let server = SidebarNodeID.server(fixture.session.uniqueIdentifier)

		#expect(fixture.tree.adjacentMove(server, upward: false)
			== SidebarOutlineMove(identity: server, parent: nil, before: nil))
		#expect(fixture.tree.proposedMove(
			identity: fixture.conversation(0), parent: fixture.other.uniqueIdentifier, childIndex: 0
		) == nil)
		#expect(fixture.tree.proposedMove(identity: fixture.conversation(1), parent: nil, childIndex: 0) == nil)
	}

	@Test("Places outside the list, headings and unknown rows are refused")
	func impossibleMovesAreRefused() {
		let fixture = Fixture(channels: ["#a", "#b"])
		let parent = fixture.session.uniqueIdentifier

		#expect(fixture.tree.proposedMove(identity: fixture.conversation(0), parent: parent, childIndex: 3) == nil)
		#expect(fixture.tree.proposedMove(identity: fixture.conversation(0), parent: parent, childIndex: -1) == nil)
		#expect(fixture.tree.proposedMove(identity: .favorites, parent: nil, childIndex: 1) == nil)
		#expect(fixture.tree.adjacentMove(.conversation("gone"), upward: true) == nil)
	}
}
