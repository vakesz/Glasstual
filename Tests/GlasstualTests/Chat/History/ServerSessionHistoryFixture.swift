// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// A session with chat history on, and what the history suites do with one.
@MainActor
protocol ServerSessionHistoryFixture {}

extension ServerSessionHistoryFixture {
	func makeHistorySession() -> TestServerSession {
		let session = TestServerSession()
		session.enableCapability(.batch)
		session.enableCapability(.serverTime)
		session.enableCapability(.messageTags)
		session.enableCapability(.chatHistory)
		session.isLoggedIn = true
		session.setConnectionTransportForTesting(.connected)
		session.forwardsProcessedMessages = true

		return session
	}

	/// The scrollback database keeps its per-view dedup index in a process-wide
	/// singleton, so anything indexed against a view outlives the test that
	/// indexed it unless the view is forgotten again.
	func withChannel(
		named name: String,
		on session: TestServerSession,
		_ body: (Conversation) throws -> Void
	) throws {
		let channel = try #require(session.findConversationOrCreate(name))
		defer { TestAppServices.host.scrollback.removeHistory(forView: channel.uniqueIdentifier, forget: true) }

		try body(channel)
	}

	func chatLine(
		messageIdentifier: String?,
		nickname: String,
		text: String,
		date: Date
	) -> ChatLine {
		var line = ChatLine()
		line.command = "privmsg"
		line.lineType = .privateMessage
		line.messageIdentifier = messageIdentifier
		line.nickname = nickname
		line.messageBody = text
		line.receivedAt = date
		line.serverTimestamp = date

		return line
	}

	func index(_ line: ChatLine, for channel: Conversation) {
		TestAppServices.host.scrollback.duplicates.indexChatLine(line, forView: channel.uniqueIdentifier)
	}

	/// The lines go in where the connection hands them over, so the batch
	/// filter and the dispatcher both run.
	func feed(_ lines: [String], to session: TestServerSession) throws {
		try #require(session.isConnected, "A session that is not connected drops every line")

		for line in lines {
			session.connectionDidReceive(line)
		}
	}

	/// What the session was handed, without the `BATCH` lines themselves.
	func delivered(to session: TestServerSession) -> [Message] {
		session.processedMessages.filter { $0.command != "BATCH" }
	}

	func message(_ line: String, on session: ServerSession) throws -> Message {
		try #require(Message(line: line, on: session))
	}

	func sentLines(of session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	func printedLines(from index: Int, on session: TestServerSession) -> [[String: Any]] {
		let count = session.printedLines.count - index
		guard count > 0 else { return [] }

		return (session.printedLines.subarray(with: NSRange(location: index, length: count)) as NSArray)
			.compactMap { $0 as? [String: Any] }
	}
}
