// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Which request a batch or a FAIL answers.
@MainActor
@Suite("Chat history request registry")
struct ChatHistoryRequestRegistryTests {
	private let session = TestServerSession()

	private func conversation(_ name: String) throws -> Conversation {
		try #require(session.findConversationOrCreate(name))
	}

	private func scrollBack(in conversation: Conversation, label: String?, connection: String? = "one") -> PendingChatHistoryRequest {
		let request = PendingChatHistoryRequest(
			kind: .scrollBack(ServerHistoryRequest(id: UUID(), before: Date(), oldestLineNumber: nil), .transcript),
			conversation: conversation,
			connectionIdentifier: connection
		)
		note(request, sent: ["BEFORE", conversation.name, "msgid=a", "100"], label: label)
		return request
	}

	private func targets(label: String?) -> PendingChatHistoryRequest {
		let request = PendingChatHistoryRequest(
			kind: .targets(.automatic, from: Date(), to: Date(), limit: 50),
			conversation: nil,
			connectionIdentifier: "one"
		)
		note(request, sent: ["TARGETS"], label: label)
		return request
	}

	private func note(_ request: PendingChatHistoryRequest, sent arguments: [String], label: String?) {
		request.noteSent(arguments, label: label, timeoutTimer: SessionTimer.once(after: 600) {})
	}

	@Test("A conversation has one slot, and TARGETS another")
	func slots() throws {
		var registry = ChatHistoryRequestRegistry()
		let channel = try conversation("#a")
		let first = scrollBack(in: channel, label: "l1")

		let firstTaken = registry.register(first)
		#expect(firstTaken)
		let takenTwice = registry.register(scrollBack(in: channel, label: "l2"))
		#expect(takenTwice == false)
		let otherTaken = try registry.register(scrollBack(in: conversation("#b"), label: "l3"))
		#expect(otherTaken)
		let targetsTaken = registry.register(targets(label: "l4"))
		#expect(targetsTaken)
		let targetsTakenTwice = registry.register(targets(label: "l5"))
		#expect(targetsTakenTwice == false)
		#expect(registry.request(for: channel.uniqueIdentifier) === first)
		#expect(registry.scrollBackCount == 2)

		let removed = registry.remove(first)
		#expect(removed)
		let removedTwice = registry.remove(first)
		#expect(removedTwice == false)
		let rest = registry.removeAll()
		#expect(rest.count == 2)
		#expect(registry.isEmpty)
	}

	@Test("A batch answers the request with its label, on the same connection")
	func labelledBatch() throws {
		var registry = ChatHistoryRequestRegistry()
		let channel = try conversation("#a")
		let request = scrollBack(in: channel, label: "l1")
		let registered = registry.register(request)
		#expect(registered)
		let key = channel.uniqueIdentifier

		#expect(registry.answered(byLabel: "l1", conversation: key, connection: "one") === request)
		#expect(registry.answered(byLabel: "l1", conversation: key, connection: "two") == nil)
		#expect(registry.answered(byLabel: "other", conversation: key, connection: "one") == nil)
		#expect(registry.answered(byLabel: nil, conversation: key, connection: "one") == nil)
	}

	@Test("Without a label a batch answers the request about its conversation")
	func unlabelledBatch() throws {
		var registry = ChatHistoryRequestRegistry()
		let channel = try conversation("#a")
		let request = scrollBack(in: channel, label: nil)
		let registered = registry.register(request)
		#expect(registered)

		#expect(registry.answered(byLabel: nil, conversation: channel.uniqueIdentifier, connection: "one") === request)
		#expect(try registry.answered(byLabel: nil, conversation: conversation("#b").uniqueIdentifier, connection: "one") == nil)
		#expect(registry.answered(byLabel: "l1", conversation: channel.uniqueIdentifier, connection: "one") == nil)
	}

	@Test("A FAIL without a label ends only the request with its subcommand")
	func failures() throws {
		var registry = ChatHistoryRequestRegistry()
		let channel = try conversation("#a")
		let request = scrollBack(in: channel, label: nil)
		let sweep = targets(label: "l4")
		let registered = registry.register(request)
		#expect(registered)
		let sweepRegistered = registry.register(sweep)
		#expect(sweepRegistered)
		let key = channel.uniqueIdentifier

		#expect(registry.failed(label: nil, conversation: key, subcommand: "BEFORE") === request)
		#expect(registry.failed(label: nil, conversation: key, subcommand: "AFTER") == nil)
		#expect(registry.failed(label: "l4", conversation: nil, subcommand: "") === sweep)
		#expect(registry.failed(label: nil, conversation: nil, subcommand: "TARGETS") === sweep)
	}

	@Test("A batch keeps the request it opened for, and entries of closed batches are dropped")
	func batches() throws {
		var registry = ChatHistoryRequestRegistry()
		let first = try scrollBack(in: conversation("#a"), label: nil)
		let second = try scrollBack(in: conversation("#b"), label: nil)
		let registered = registry.register(first)
		#expect(registered)
		registry.associate(first, withBatch: "t1") { _ in true }
		registry.remove(first)
		registry.associate(second, withBatch: "t2") { $0 == "t1" }
		let answered = registry.takeRequest(answeredByBatch: "t1")
		#expect(answered === first)
		let answeredTwice = registry.takeRequest(answeredByBatch: "t1")
		#expect(answeredTwice == nil)

		registry.associate(first, withBatch: "t3") { _ in false }
		let forgotten = registry.takeRequest(answeredByBatch: "t2")
		#expect(forgotten == nil)
	}
}
