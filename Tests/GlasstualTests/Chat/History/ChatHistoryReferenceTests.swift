// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("History message references")
struct ChatHistoryReferenceTests {
	@Test("A msgid-only server receives an exact identifier and cannot be sent invalid references",
	      arguments: ["valid-id", "é", "e\u{301}", "", ":invalid", "two words", "line\nfeed"])
	func identifierPagination(_ identifier: String) throws {
		let session = TestServerSession()
		session.isLoggedIn = true
		session.enableCapability([.batch, .serverTime, .messageTags, .chatHistory])
		session.supportInfo.processConfigurationData("MSGREFTYPES=msgid")
		let channel = try #require(session.findConversationOrCreate("#history"))
		defer { session.chatHistory.connectionDidReset() }
		let request = ServerHistoryRequest(id: UUID(), before: Date(timeIntervalSince1970: 100),
		                                   oldestLineNumber: "local", messageIdentifier: identifier)
		let valid = !identifier.isEmpty && !identifier.hasPrefix(":") && !identifier.contains(" ") && !identifier.contains("\n")
		#expect(session.chatHistory.requests.canRequestPage(in: channel, request) == valid)
		#expect(session.chatHistory.requests.requestPage(request, in: channel) == valid)
		let lines = session.sentLines.compactMap { $0 as? String }
		if valid {
			#expect(lines == ["CHATHISTORY BEFORE #history msgid=\(identifier) 100"])
		} else {
			#expect(lines.isEmpty)
		}
	}

	@Test("Local events cannot move the catch-up cursor beyond the last server timestamp", arguments: [false, true])
	func localEventsDoNotSkipMissedHistory(_ hasServerMessage: Bool) throws {
		let session = TestServerSession()
		session.isLoggedIn = true
		session.enableCapability([.batch, .serverTime, .messageTags, .chatHistory])
		let channel = try #require(session.findConversationOrCreate("#history"))
		let duplicates = TestAppServices.host.scrollback.duplicates
		defer { duplicates.forgetViewIfEmpty(channel.uniqueIdentifier) }
		var known = ChatLine()
		known.lineType = .privateMessage
		known.receivedAt = Date(timeIntervalSince1970: 100.5)
		known.serverTimestamp = hasServerMessage ? known.receivedAt : nil
		var local = ChatLine()
		local.lineType = .debug
		local.receivedAt = Date(timeIntervalSince1970: 5000)
		duplicates.indexChatLines([known, local], forView: channel.uniqueIdentifier)
		defer {
			duplicates.forgetLines([known.uniqueIdentifier, local.uniqueIdentifier], inView: channel.uniqueIdentifier)
		}
		session.chatHistory.catchUp(channel)
		/* The catch-up counts from the last server timestamp, five seconds
		 early; with none, it asks for the latest page. */
		let expected = hasServerMessage
			? "CHATHISTORY AFTER #history timestamp=1970-01-01T00:01:35.500Z 100"
			: "CHATHISTORY LATEST #history * 100"
		#expect(session.sentLines.compactMap { $0 as? String } == [expected])
		session.stopAllTimers()
	}

	@Test("A labeled legacy error numeric promptly retires its history request", arguments: [401, 461, 499])
	func numericHistoryFailure(_ numeric: Int) throws {
		let session = TestServerSession()
		session.isLoggedIn = true
		session.enableCapability([.batch, .labeledResponse, .serverTime, .messageTags, .chatHistory])
		let channel = try #require(session.findConversationOrCreate("#history"))
		let request = ServerHistoryRequest(id: UUID(), before: Date(timeIntervalSince1970: 100), oldestLineNumber: nil)
		#expect(session.chatHistory.requests.requestPage(request, in: channel))
		let pending = try #require(session.chatHistory.requests.request(for: channel.uniqueIdentifier))
		let label = try #require(pending.label)
		let message = try #require(Message(line: "@label=\(label) :server \(numeric) me CHATHISTORY :Rejected", on: session))
		session.dispatchIncomingMessage(message)
		#expect(session.chatHistory.requests.isEmpty)
		#expect(pending.timeoutTimer == nil)
		#expect(session.chatHistory.requests.canRequestPage(in: channel))
		#expect(session.printedLines.count > 0, "The numeric still follows its ordinary presentation path")
	}

	@Test("An unlabelled error cannot cancel history that later arrives")
	func unlabelledNumericDoesNotCancelHistory() throws {
		let session = TestServerSession()
		session.isLoggedIn = true
		session.enableCapability([.batch, .serverTime, .messageTags, .chatHistory])
		let channel = try #require(session.findConversationOrCreate("#history"))
		let socket = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = socket
		session.setConnectionTransportForTesting(.connected)
		session.forwardsProcessedMessages = true
		let request = ServerHistoryRequest(id: UUID(), before: Date(timeIntervalSince1970: 100), oldestLineNumber: nil)
		#expect(session.chatHistory.requests.requestPage(request, in: channel))
		let pending = try #require(session.chatHistory.requests.request(for: channel.uniqueIdentifier))
		#expect(pending.label == nil)

		session.connectionDidReceive(":server 404 me #history :Cannot send to channel")

		#expect(session.chatHistory.requests.request(for: channel.uniqueIdentifier) === pending)

		for wire in [
			":server BATCH +history chathistory #history",
			"@batch=history;time=1970-01-01T00:00:50.000Z :alice!u@h PRIVMSG #history :older",
			":server BATCH -history",
		] {
			session.connectionDidReceive(wire)
		}

		#expect(session.chatHistory.requests.isEmpty)
		#expect(pending.timeoutTimer == nil)
		#expect(session.processedMessages.filter { $0.remoteCommand == .privmsg }.count == 1)
	}

	@Test("Message identifier support respects advertisement removal and reconnect", arguments: [
		("msgid", true), ("timestamp", false), ("timestamp,msgid", true), ("future", false), ("", false),
	])
	func advertisedReferences(_ advertisement: String, _ supported: Bool) {
		let support = SupportInfo()
		#expect(support.chatHistorySupportsMessageIdentifiers)
		support.processConfigurationData("MSGREFTYPES=\(advertisement)")
		#expect(support.chatHistorySupportsMessageIdentifiers == supported)
		support.processConfigurationData("-MSGREFTYPES")
		#expect(support.chatHistorySupportsMessageIdentifiers)
		support.processConfigurationData("MSGREFTYPES=timestamp")
		support.reset()
		#expect(support.chatHistorySupportsMessageIdentifiers)
	}

	enum RefusedPage: CaseIterable {
		case scrollBack, catchUp, gapFill
	}

	private struct Fixture {
		let session: TestServerSession
		let channel: Conversation
		let presentation: ChatHistoryRecordingPresentation
	}

	private func labelledFixture(newest identifier: String?) throws -> Fixture {
		let session = TestServerSession()
		session.isLoggedIn = true
		session.enableCapability([.batch, .labeledResponse, .serverTime, .messageTags])
		let channel = try #require(session.findConversationOrCreate("#refusal"))
		channel.activate()
		session.enableCapability(.chatHistory)
		let presentation = ChatHistoryRecordingPresentation()
		presentation.newestIdentifier = identifier
		channel.presentation = presentation
		session.sentLines.removeAllObjects()
		return Fixture(session: session, channel: channel, presentation: presentation)
	}

	private func refuseLastRequest(of session: TestServerSession) throws {
		let line = try #require(session.sentLines.lastObject as? String)
		let words = line.split(separator: " ").map(String.init)
		let failure = try #require(Message(
			line: "\(words[0]) :irc.example.net FAIL CHATHISTORY INVALID_MSGREFTYPE \(words[2]) #refusal :No msgid",
			on: session
		))
		session.receiveStandardReply(failure)
	}

	@Test("A refused message identifier asks for the same page by time, once", arguments: RefusedPage.allCases)
	func refusedIdentifierIsAskedByTimeOnce(_ page: RefusedPage) throws {
		let fixture = try labelledFixture(newest: "known")
		let (session, channel) = (fixture.session, fixture.channel)
		defer { withExtendedLifetime(fixture.presentation) { session.stopAllTimers() } }
		let time = Date(timeIntervalSince1970: 1000)
		var known = ChatLine()
		known.lineType = .privateMessage
		known.receivedAt = time
		known.serverTimestamp = time
		let duplicates = TestAppServices.host.scrollback.duplicates
		duplicates.indexChatLine(known, forView: channel.uniqueIdentifier)
		defer { duplicates.forgetLines([known.uniqueIdentifier], inView: channel.uniqueIdentifier) }

		switch page {
		case .scrollBack:
			let request = ServerHistoryRequest(id: UUID(), before: time, oldestLineNumber: nil, messageIdentifier: "known")
			#expect(session.chatHistory.requests.requestPage(request, in: channel))
		case .catchUp:
			session.chatHistory.catchUp(channel)
		case .gapFill:
			session.chatHistory.requests.recordGap(ChatHistoryGap(
				after: ChatHistoryPosition(messageIdentifier: "known", time: time), before: nil
			), in: channel)
			#expect(session.chatHistory.fillGap(in: channel))
		}
		#expect((session.sentLines.lastObject as? String)?.contains(" msgid=known ") == true)

		try refuseLastRequest(of: session)
		#expect(session.sentLines.count == 2)
		#expect((session.sentLines.lastObject as? String)?.contains(" timestamp=1970-01-01T00:16:") == true)

		try refuseLastRequest(of: session)
		#expect(session.sentLines.count == 2)
		#expect(session.chatHistory.requests.isEmpty)
	}

	@Test("A refused search around a message identifier finds nothing", .timeLimit(.minutes(1)))
	func refusedContextAnswersFalse() async throws {
		let fixture = try labelledFixture(newest: nil)
		let (session, channel) = (fixture.session, fixture.channel)
		defer { withExtendedLifetime(fixture.presentation) { session.stopAllTimers() } }

		let request = Task { await session.chatHistory.requests.requestMessageContext(identifier: "xyz", in: channel) }
		try await Eventually.until("the request") { session.sentLines.count == 1 }
		try refuseLastRequest(of: session)

		#expect(await request.value == false)
		#expect(session.sentLines.count == 1)
		#expect(session.chatHistory.requests.referenceSupport.messageIdentifiers == false)
	}
}
