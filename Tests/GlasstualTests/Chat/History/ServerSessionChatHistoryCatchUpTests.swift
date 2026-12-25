// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Catch-up on join, the gap it may leave, and filling that gap.
@MainActor
@Suite("Chat history catch-up on a session")
struct ServerSessionChatHistoryCatchUpTests {
	private struct Fixture {
		let session: TestServerSession
		let channel: Conversation
		let presentation: ChatHistoryRecordingPresentation
	}

	private func makeFixture(limit: UInt = 2) throws -> Fixture {
		let session = TestServerSession()
		session.enableCapability(.batch)
		session.enableCapability(.serverTime)
		session.enableCapability(.messageTags)
		session.enableCapability(.labeledResponse)
		session.supportInfo.processConfigurationData("CHATHISTORY=\(limit)")
		session.isLoggedIn = true
		session.setConnectionTransportForTesting(.connected)
		session.forwardsProcessedMessages = true
		let channel = try #require(session.findConversationOrCreate("#chat"))
		// Joined before history is on, so joining asks for nothing yet.
		channel.activate()
		session.enableCapability(.chatHistory)
		let presentation = ChatHistoryRecordingPresentation()
		presentation.newestIdentifier = "known"
		channel.presentation = presentation
		return Fixture(session: session, channel: channel, presentation: presentation)
	}

	private func sent(by session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	private func label(of line: String) throws -> String {
		try #require(line.split(separator: " ").first.map { String($0.dropFirst("@label=".count)) })
	}

	private func feed(_ lines: [String], to session: TestServerSession) throws {
		try #require(session.isConnected, "A session that is not connected drops every line")
		for line in lines {
			session.connectionDidReceive(line)
		}
	}

	/// `m1`, `m2` and so on are a second apart, and any other message is a
	/// minute after them.
	private func time(of identifier: String) -> String {
		let second = Int(identifier.dropFirst()) ?? 60
		return ISO8601Timestamp.string(from: Date(timeIntervalSince1970: 1_793_491_200 + TimeInterval(second)))
	}

	private func position(_ identifier: String) -> ChatHistoryPosition {
		ChatHistoryPosition(messageIdentifier: identifier, time: ISO8601Timestamp.date(from: time(of: identifier)))
	}

	/// A labelled page of `identifiers`, as the server answers one.
	private func page(_ identifiers: [String], label: String, token: String) -> [String] {
		[":irc.example.net BATCH +\(token) chathistory #chat"].map { "@label=\(label) " + $0 }
			+ identifiers.map { "@batch=\(token);msgid=\($0);time=\(time(of: $0)) :a!u@h PRIVMSG #chat :\($0)" }
			+ [":irc.example.net BATCH -\(token)"]
	}

	@Test("Joining asks AFTER the newest known message, labelled, and goes on until a page is empty")
	func catchUpPagesForward() throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { withExtendedLifetime(presentation) {} }
		defer { session.stopAllTimers() }

		session.chatHistory.catchUp(channel)
		let first = try #require(sent(by: session).last)
		#expect(first.hasPrefix("@label=history-"))
		#expect(first.hasSuffix("CHATHISTORY AFTER #chat msgid=known 2"))

		try feed(page(["m1", "m2"], label: label(of: first), token: "p1"), to: session)
		let second = try #require(sent(by: session).last)
		#expect(second.hasSuffix("CHATHISTORY AFTER #chat msgid=m2 2"))

		try feed(page(["m3"], label: label(of: second), token: "p2"), to: session)
		let third = try #require(sent(by: session).last)
		#expect(third.hasSuffix("CHATHISTORY AFTER #chat msgid=m3 2"))

		try feed(page([], label: label(of: third), token: "p3"), to: session)
		#expect(session.chatHistory.requests.isEmpty)
		#expect(session.chatHistory.requests.gaps.isEmpty)
	}

	@Test("A scroll-back page is refused while a catch-up runs")
	func scrollBackWaits() throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { withExtendedLifetime(presentation) {} }
		defer { session.stopAllTimers() }

		session.chatHistory.catchUp(channel)
		let request = ServerHistoryRequest(id: UUID(), before: Date(), oldestLineNumber: nil)

		#expect(session.chatHistory.requests.requestPage(request, in: channel) == false)
	}

	@Test("The server's end tag ends the catch-up, and context messages are not where the next page starts")
	func endAndContextTags() throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { withExtendedLifetime(presentation) { session.stopAllTimers() } }

		session.chatHistory.catchUp(channel)
		let first = try label(of: #require(sent(by: session).last))
		try feed([
			"@label=\(first) :irc.example.net BATCH +c chathistory #chat",
			"@batch=c;msgid=m1;time=\(time(of: "m1")) :a!u@h PRIVMSG #chat :m1",
			"@batch=c;msgid=m9;draft/chathistory-context;time=\(time(of: "m9")) :a!u@h PRIVMSG #chat :context",
			":irc.example.net BATCH -c",
		], to: session)
		#expect(session.processedMessages.compactMap(\.messageIdentifier) == ["m1", "m9"])
		let second = try #require(sent(by: session).last)
		#expect(second.hasSuffix("CHATHISTORY AFTER #chat msgid=m1 2"))

		try feed([
			"@label=\(label(of: second));draft/chathistory-end :irc.example.net BATCH +e chathistory #chat",
			"@batch=e;msgid=m2;time=\(time(of: "m2")) :a!u@h PRIVMSG #chat :m2",
			":irc.example.net BATCH -e",
		], to: session)
		#expect(sent(by: session).last == second)
		#expect(session.chatHistory.requests.isEmpty)
	}

	enum Interruption: CaseIterable {
		case failure, timeout, incompleteBatch
	}

	@Test("A catch-up that stops early leaves a gap after the last line it got", arguments: Interruption.allCases)
	func interruptionLeavesAGap(_ interruption: Interruption) throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { session.stopAllTimers() }

		session.chatHistory.catchUp(channel)
		try feed(page(["m1", "m2"], label: label(of: #require(sent(by: session).last)), token: "p1"), to: session)
		let second = try label(of: #require(sent(by: session).last))
		switch interruption {
		case .failure:
			try feed(["@label=\(second) :irc.example.net FAIL CHATHISTORY MESSAGE_ERROR AFTER #chat :Nope"], to: session)
		case .timeout:
			try session.chatHistory.requests.didTimeOut(#require(session.chatHistory.requests.request(for: channel.uniqueIdentifier)))
		case .incompleteBatch:
			try feed([
				"@label=\(second) :irc.example.net BATCH +w labeled-response",
				"@batch=w :irc.example.net BATCH +p2 chathistory #chat",
				":irc.example.net BATCH -w",
			], to: session)
		}

		#expect(session.chatHistory.requests.isEmpty)
		#expect(session.chatHistory.requests.gaps[channel.uniqueIdentifier] == ChatHistoryGap(after: position("m2"), before: nil))
		#expect(presentation.states.last == .failed(reason: interruption == .failure ? "Nope" : nil))

		#expect(session.chatHistory.fillGap(in: channel))
		#expect(sent(by: session).last?.hasSuffix("CHATHISTORY AFTER #chat msgid=m2 2") == true)
	}

	@Test("A server that has no history for the conversation leaves no gap", arguments: ["INVALID_TARGET", "INVALID_PARAMS"])
	func refusedTargetLeavesNoGap(_ code: String) throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { session.stopAllTimers() }

		session.chatHistory.catchUp(channel)
		let request = try label(of: #require(sent(by: session).last))
		try feed(["@label=\(request) :irc.example.net FAIL CHATHISTORY \(code) AFTER #chat :Nope"], to: session)

		#expect(session.chatHistory.requests.isEmpty)
		#expect(session.chatHistory.requests.gaps.isEmpty)
		#expect(presentation.states.isEmpty)
		#expect(session.chatHistory.requests.isAvailable(for: channel) == false)
	}

	@Test("A gap outlives the connection, and is offered again by the next one")
	func gapSurvivesAReset() throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { session.stopAllTimers() }
		let gap = ChatHistoryGap(after: position("m1"), before: nil)
		session.chatHistory.requests.recordGap(gap, in: channel)

		session.chatHistory.connectionDidReset()
		#expect(presentation.states == [.none])
		#expect(session.chatHistory.requests.gaps[channel.uniqueIdentifier] == gap)

		session.chatHistory.catchUp(channel)
		#expect(presentation.states == [.none, .missing])
	}

	@Test("A connection lost during a catch-up leaves a gap, which the next catch-up closes unless something was read since",
	      arguments: [true, false])
	func lostConnectionLeavesAGap(readsMoreFirst: Bool) throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { withExtendedLifetime(presentation) { session.stopAllTimers() } }

		session.chatHistory.catchUp(channel)
		try feed(page(["m1", "m2"], label: label(of: #require(sent(by: session).last)), token: "p1"), to: session)
		session.chatHistory.connectionDidReset()
		#expect(session.chatHistory.requests.gaps[channel.uniqueIdentifier]
			== ChatHistoryGap(after: position("m2"), before: nil))

		presentation.newestIdentifier = readsMoreFirst ? "live" : "m2"
		session.chatHistory.catchUp(channel)
		#expect(session.chatHistory.requests.gaps.isEmpty != readsMoreFirst)
		#expect(presentation.states.contains(.missing) == readsMoreFirst)
		#expect((presentation.states.last == MissingServerHistoryState.none) != readsMoreFirst)
	}

	@Test("A catch-up covers a gap that starts no earlier than it does", arguments: [
		// The first catch-up never got a page, so the gap starts at its fuzzed time.
		GapCoverage(start: ("m1", 95), known: ("m1", 100), isCovered: true),
		GapCoverage(start: (nil, 95), known: (nil, 100), isCovered: true),
		GapCoverage(start: (nil, 95), known: (nil, 101), isCovered: false),
		// The page ended in a line that is not a message.
		GapCoverage(start: ("join", 100), known: ("m1", 100), isCovered: true),
		GapCoverage(start: ("join", 100), known: ("live", 103), isCovered: false),
	])
	func gapCoverage(_ coverage: GapCoverage) {
		let gap = ChatHistoryGap(after: coverage.start, before: nil)
		#expect(gap.isCovered(byCatchingUpFrom: coverage.known) == coverage.isCovered)
	}

	@Test("A catch-up wanted during a scroll-back page goes out after it, from the line that was the newest then")
	func catchUpWaitsForScrollBack() throws {
		let fixture = try makeFixture()
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { withExtendedLifetime(presentation) { session.stopAllTimers() } }
		let request = ServerHistoryRequest(id: UUID(), before: Date(), oldestLineNumber: nil)
		try #require(session.chatHistory.requests.requestPage(request, in: channel))
		let scrollBack = try label(of: #require(sent(by: session).last))
		let count = sent(by: session).count

		session.chatHistory.catchUp(channel)
		#expect(sent(by: session).count == count)
		presentation.newestIdentifier = "live"
		try feed(page(["m1"], label: scrollBack, token: "s1"), to: session)

		#expect(sent(by: session).last?.hasSuffix("CHATHISTORY AFTER #chat msgid=known 2") == true)
	}

	@Test("Reaching the page cap records a gap, and filling it archives the lines instead of drawing them")
	func gapIsRecordedAndFilled() throws {
		let fixture = try makeFixture(limit: 1)
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { session.stopAllTimers() }

		session.chatHistory.catchUp(channel)
		for index in 1 ... ChatHistoryPolicy.maximumPagingPages {
			try feed(page(["m\(index)"], label: label(of: #require(sent(by: session).last)), token: "p\(index)"), to: session)
		}
		let latest = try #require(sent(by: session).last)
		#expect(latest.hasSuffix("CHATHISTORY LATEST #chat * 1"))
		try feed(page(["live"], label: label(of: latest), token: "live"), to: session)

		#expect(session.chatHistory.requests.gaps[channel.uniqueIdentifier]
			== ChatHistoryGap(after: position("m10"), before: position("live")))
		#expect(presentation.states.last == .missing)

		let printedBeforeFill = presentation.printed.count
		#expect(session.chatHistory.fillGap(in: channel))
		let fill = try #require(sent(by: session).last)
		#expect(fill.hasSuffix("CHATHISTORY BETWEEN #chat msgid=m10 msgid=live 1"))
		#expect(presentation.states.last == .loading)

		try feed([
			"@label=\(label(of: fill)) :irc.example.net BATCH +f chathistory #chat",
			":irc.example.net BATCH -f",
		], to: session)

		#expect(session.chatHistory.requests.gaps.isEmpty)
		#expect(presentation.states.last == MissingServerHistoryState.none)
		#expect(presentation.printed.count == printedBeforeFill)
	}

	@Test("A gap-fill page goes to the archive, not to the end of the transcript")
	func gapFillLinesAreArchived() throws {
		let fixture = try makeFixture(limit: 5)
		let (session, channel, presentation) = (fixture.session, fixture.channel, fixture.presentation)
		defer { session.stopAllTimers() }
		session.chatHistory.requests.recordGap(ChatHistoryGap(after: position("m0"), before: position("live")), in: channel)
		// Lines take the real printing path, which is where a fill collects them.
		session.linePrintObserver = nil

		#expect(session.chatHistory.fillGap(in: channel))
		let fill = try #require(sent(by: session).last)
		try feed(page(["m1", "m2"], label: label(of: fill), token: "g"), to: session)
		try feed(page([], label: label(of: #require(sent(by: session).last)), token: "end"), to: session)

		#expect(presentation.archived.map(\.messageIdentifier) == ["m1", "m2"])
		#expect(presentation.printed.isEmpty)
		#expect(session.chatHistory.requests.gaps.isEmpty)
	}

	@Test("/chathistory fill with nothing missing says so")
	func fillWithNothingMissing() throws {
		let fixture = try makeFixture()
		let (session, presentation) = (fixture.session, fixture.presentation)
		defer { withExtendedLifetime(presentation) {} }

		session.sendCommand("chathistory fill", completeTarget: true, target: "#chat")

		let printed = (session.printedLines as NSArray).compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(printed.last == String(localized: .ChatHistory.chatHistoryNothingMissing("#chat")))
	}
}

/// A gap's start and the newest line known when the next catch-up begins.
nonisolated struct GapCoverage: Sendable {
	let start: ChatHistoryPosition
	let known: ChatHistoryPosition
	let isCovered: Bool

	init(start: (String?, TimeInterval), known: (String?, TimeInterval), isCovered: Bool) {
		self.start = ChatHistoryPosition(messageIdentifier: start.0, time: Date(timeIntervalSince1970: start.1))
		self.known = ChatHistoryPosition(messageIdentifier: known.0, time: Date(timeIntervalSince1970: known.1))
		self.isCovered = isCovered
	}
}
