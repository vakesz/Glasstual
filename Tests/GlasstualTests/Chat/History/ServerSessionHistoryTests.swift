// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Chat history and batches", .serialized)
struct ServerSessionHistoryTests: ServerSessionHistoryFixture {
	@discardableResult
	private func requestPage(before date: Date, in channel: Conversation, of session: TestServerSession) -> Bool {
		session.requestServerHistory(ServerHistoryRequest(id: UUID(), before: date, oldestLineNumber: nil), in: channel)
	}

	private func capabilityCommands(of session: TestServerSession) -> [String] {
		(session.sentCapabilityCommands as NSArray).compactMap { $0 as? String }
	}

	private func printedLine(at index: Int, on session: TestServerSession) -> [String: Any]? {
		session.printedLines[index] as? [String: Any]
	}

	@Test("Chat history is only requested once the capabilities it depends on are there")
	func chatHistoryIsRequestedOnlyWithItsDependencies() throws {
		let session = TestServerSession()
		let partialList = try message(
			":irc.example.net CAP * LS :draft/chathistory draft/read-marker",
			on: session
		)

		session.handleCapabilityOrAuthenticationRequest(partialList)

		#expect(capabilityCommands(of: session) == ["REQ draft/read-marker"])

		let complete = TestServerSession()
		let completeList = try message(
			":irc.example.net CAP * LS :batch server-time message-tags draft/chathistory draft/read-marker",
			on: complete
		)

		complete.handleCapabilityOrAuthenticationRequest(completeList)

		/* `chathistory` waits: its dependencies are offered but not yet
		 acknowledged, so only the four that stand on their own go out. */
		#expect(capabilityCommands(of: complete) == [
			"REQ message-tags batch draft/read-marker server-time",
		])

		let acknowledgement = try message(":irc.example.net CAP me ACK :draft/chathistory", on: complete)

		complete.handleCapabilityOrAuthenticationRequest(acknowledgement)

		#expect(complete.isCapabilityEnabled(.chatHistory) == false)
		try complete.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP me ACK :batch server-time message-tags", on: complete
		))
		#expect(complete.isCapabilityEnabled(.chatHistory))
	}

	@Test("A msgid-only history server receives LATEST * and no unsupported timestamp request")
	func historyHonorsMessageReferenceTypes() throws {
		let session = makeHistorySession()
		session.supportInfo.processConfigurationData("MSGREFTYPES=msgid")
		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_725_000_000)
			index(chatLine(messageIdentifier: "known", nickname: "alice", text: "hello", date: date), for: channel)
			session.requestChatHistory(for: channel)
			let request = ServerHistoryRequest(id: UUID(), before: date, oldestLineNumber: nil)
			#expect(session.requestServerHistory(request, in: channel) == false)
			#expect(session.canRetryServerHistory(for: channel) == false)
			#expect(session.chatHistory.requests.isEmpty)
			#expect(sentLines(of: session) == ["CHATHISTORY LATEST #chat * 100"])
		}
	}

	@Test("The request limit comes from ISUPPORT, in either of its spellings")
	func chatHistoryLimitComesFromISupport() {
		let session = makeHistorySession()

		#expect(session.chatHistoryRequestLimit() == 100)

		session.supportInfo.processConfigurationData("CHATHISTORY=50")
		#expect(session.supportInfo.chatHistoryMaximumLines == 50)
		#expect(session.chatHistoryRequestLimit() == 50)

		session.supportInfo.processConfigurationData("draft/CHATHISTORY=20")
		#expect(session.chatHistoryRequestLimit() == 20)

		session.supportInfo.processConfigurationData("CHATHISTORY=1000")
		#expect(session.chatHistoryRequestLimit() == 100)
	}

	@Test("A LATEST request asks from the newest local line once there is one")
	func latestRequestUsesStarWithoutLocalScrollbackAndTimestampWithIt() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			session.requestChatHistory(for: channel)
			#expect(sentLines(of: session) == ["CHATHISTORY LATEST #chat * 100"])

			let date = Date(timeIntervalSince1970: 1_700_000_000.5)
			index(chatLine(messageIdentifier: "m1", nickname: "a", text: "hi", date: date), for: channel)

			session.requestChatHistory(for: channel)

			/* With a line known, the catch-up asks for what came after it, five
			 seconds early so lines within clock skew are not missed. */
			#expect(
				sentLines(of: session).last == "CHATHISTORY AFTER #chat timestamp=2023-11-14T22:13:15.500Z 100"
			)
		}
	}

	@Test("Nothing is requested without the chat history capability")
	func latestRequestNeedsTheCapability() throws {
		let session = TestServerSession()
		session.isLoggedIn = true

		try withChannel(named: "#chat", on: session) { channel in
			session.requestChatHistory(for: channel)

			#expect(session.sentLines.count == 0)
		}
	}

	@Test("A BEFORE request is sent once per target until the server answers it")
	func beforeRequestIsSentOncePerTargetUntilAnswered() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			let oldest = Date(timeIntervalSince1970: 1_700_000_000)

			requestPage(before: oldest, in: channel, of: session)
			requestPage(before: oldest, in: channel, of: session)

			#expect(sentLines(of: session) == [
				"CHATHISTORY BEFORE #chat timestamp=2023-11-14T22:13:20.000Z 100",
			])

			try feed([
				":irc.example.net BATCH +h1 chathistory #chat",
				"@batch=h1;msgid=x1;time=2023-11-14T22:00:00.000Z :a!u@h PRIVMSG #chat :older",
				":irc.example.net BATCH -h1",
			], to: session)

			#expect(session.processedMessages.count == 1)

			requestPage(before: Date(timeIntervalSince1970: 1_699_999_200), in: channel, of: session)
			#expect(session.sentLines.count == 2)
		}
	}

	@Test("A target the server refused is reported once and never asked again")
	func failedTargetIsReportedOnceAndNotRetried() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			let latestFailure = try message(
				":irc.example.net FAIL CHATHISTORY INVALID_TARGET LATEST #chat :No history for #chat",
				on: session
			)
			let beforeFailure = try message(
				":irc.example.net FAIL CHATHISTORY INVALID_TARGET BEFORE #chat :No history for #chat",
				on: session
			)

			session.receiveStandardReply(latestFailure)
			session.receiveStandardReply(beforeFailure)

			#expect(session.printedLines.count == 1)
			#expect(
				printedLine(at: 0, on: session)?["messageBody"] as? String
					== "FAIL CHATHISTORY/INVALID_TARGET: No history for #chat"
			)

			session.requestChatHistory(for: channel)
			requestPage(before: Date(), in: channel, of: session)

			#expect(session.sentLines.count == 0)
		}
	}

	@Test("Cancelling an unlabeled BEFORE retires its slot until the old wire response arrives")
	func unlabeledCancellationCannotConsumeARetry() throws {
		let session = makeHistorySession()
		try withChannel(named: "#chat", on: session) { channel in
			session.setConnectionTransportForTesting(.connected)
			let socket = Connection(config: ConnectionConfig(), onSession: session)
			session.socket = socket
			session.forwardsProcessedMessages = true
			let before = Date(timeIntervalSince1970: 100)
			requestPage(before: before, in: channel, of: session)
			let pending = try #require(session.chatHistory.requests.request(for: channel.uniqueIdentifier)?.scrollBackRequest)
			session.cancelServerHistoryRequest(pending)
			requestPage(before: before, in: channel, of: session)
			#expect(session.sentLines.count == 1)
			for wire in [
				"BATCH +retired chathistory #chat",
				"@batch=retired;time=1970-01-01T00:00:50.000Z :alice!u@h PRIVMSG #chat :retired",
				"BATCH -retired",
			] {
				session.connectionDidReceive(wire)
			}
			#expect(session.processedMessages.filter { $0.remoteCommand == .privmsg }.isEmpty)
			#expect(session.chatHistory.requests.isEmpty)
			requestPage(before: before, in: channel, of: session)
			#expect(session.sentLines.count == 2)
			session.resetChatHistoryState()
		}
	}

	/** The retired slot is what the transcript has to be able to see.

	 An unlabelled request that timed out keeps its slot for the rest of the
	 connection, so a Retry button would send nothing. The view asks first and
	 hides the button instead of offering a dead one. */
	@Test("A retired slot reports that no retry is possible")
	func retiredSlotReportsThatRetryIsUnavailable() throws {
		let session = makeHistorySession()
		try withChannel(named: "#chat", on: session) { channel in
			#expect(session.canRetryServerHistory(for: channel))

			let before = Date(timeIntervalSince1970: 100)
			requestPage(before: before, in: channel, of: session)

			// A request in flight is not a retry opportunity either.
			#expect(session.canRetryServerHistory(for: channel) == false)

			let pending = try #require(session.chatHistory.requests.request(for: channel.uniqueIdentifier)?.scrollBackRequest)
			session.cancelServerHistoryRequest(pending)

			#expect(session.chatHistory.requests.request(for: channel.uniqueIdentifier)?.isRetired == true)
			#expect(session.canRetryServerHistory(for: channel) == false)

			session.resetChatHistoryState()

			#expect(session.canRetryServerHistory(for: channel))
		}
	}

	@Test("ZNC playback is only asked for when chat history is unavailable")
	func chatHistoryWinsOverZNCPlayback() {
		let session = makeHistorySession()
		session.enableCapability(.playback)

		session.requestPlayback()
		#expect(session.sentLines.count == 0)

		session.disableCapability(.chatHistory)
		session.requestPlayback()

		#expect(sentLines(of: session) == ["PRIVMSG *playback :play * 0"])
	}

	@Test("A typed /chathistory command reaches the server unchanged")
	func chatHistoryCommandIsPassedThrough() {
		let session = makeHistorySession()

		session.sendCommand(
			"/chathistory AROUND #chat timestamp=2023-11-14T22:13:20.000Z 10",
			completeTarget: false,
			target: nil
		)

		#expect(sentLines(of: session) == [
			"CHATHISTORY AROUND #chat timestamp=2023-11-14T22:13:20.000Z 10",
		])
	}

	@Test("A replayed line is marked replayed, and one already on screen is dropped")
	func replayedLinesAreMarkedAndDeduplicatedByMessageIdentifier() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_700_000_000)

			index(chatLine(messageIdentifier: "seen", nickname: "a", text: "one", date: date), for: channel)
			index(chatLine(messageIdentifier: nil, nickname: "b", text: "two", date: date), for: channel)

			try feed([
				":irc.example.net BATCH +h1 chathistory #chat",
				"@batch=h1;msgid=seen;time=2023-11-14T22:13:20.000Z :a!u@h PRIVMSG #chat :one",
				"@batch=h1;time=2023-11-14T22:13:20.000Z :b!u@h PRIVMSG #chat :two",
				"@batch=h1;time=2023-11-14T22:13:20.000Z :b!u@h PRIVMSG #chat :two again",
				"@batch=h1;msgid=new;time=2023-11-14T22:13:21.000Z :c!u@h PRIVMSG #chat :three",
				":irc.example.net BATCH -h1",
			], to: session)

			let messages = session.processedMessages
			let everyMessageIsReplayed = messages.allSatisfy(\.isReplayed)

			#expect(messages.map(\.sequence) == ["two again", "three"])
			#expect(everyMessageIsReplayed)
		}
	}

	@Test("Without a message identifier a duplicate is found by time, sender and text")
	func duplicateCheckFallsBackToTimestampSenderAndText() throws {
		let session = makeHistorySession()

		try withChannel(named: "#chat", on: session) { channel in
			let date = Date(timeIntervalSince1970: 1_700_000_000)

			index(chatLine(messageIdentifier: nil, nickname: "b", text: "two", date: date), for: channel)

			var sameLine = try message("@time=2023-11-14T22:13:20.000Z :b!u@h PRIVMSG #chat :two", on: session)
			var otherSender = try message("@time=2023-11-14T22:13:20.000Z :c!u@h PRIVMSG #chat :two", on: session)
			var otherTime = try message("@time=2023-11-14T22:13:21.000Z :b!u@h PRIVMSG #chat :two", on: session)
			let noTime = try message(":b!u@h PRIVMSG #chat :two", on: session)

			sameLine.isReplayed = true
			otherSender.isReplayed = true
			otherTime.isReplayed = true
			#expect(session.chatHistoryMessageIsDuplicate(sameLine))
			#expect(session.chatHistoryMessageIsDuplicate(otherSender) == false)
			#expect(session.chatHistoryMessageIsDuplicate(otherTime) == false)
			#expect(session.chatHistoryMessageIsDuplicate(noTime) == false)
		}
	}
}
