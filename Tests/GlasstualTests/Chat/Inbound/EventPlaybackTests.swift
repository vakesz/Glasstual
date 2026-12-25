// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Events a server repeats from history are drawn, and change nothing else.
@MainActor
@Suite("Event playback")
struct EventPlaybackTests: ServerSessionHistoryFixture {
	private static let time = "2023-11-14T22:00:00.000Z"

	/// One of each event, and of what else a page may hold that would change
	/// what the session knows now.
	private static let everyEvent = [
		":dave!u@h JOIN #chat",
		":me!u@h JOIN #chat",
		":alice!u@h PART #chat :later",
		":me!u@h PART #chat :later",
		":bob!u@h QUIT :gone",
		":op!u@h KICK #chat alice :out",
		":op!u@h KICK #chat me :out",
		":alice!u@h NICK alicia",
		":me!u@h NICK myself",
		":op!u@h MODE #chat +o-n bob",
		":op!u@h TOPIC #chat :an old topic",
	]
	private static let otherChanges = [
		":irc.example.net 332 me #chat :an old topic",
		":irc.example.net 353 me = #chat :me ghost",
		":alice!u@h AWAY :out",
		":alice!u@h ACCOUNT other",
		":alice!u@h CHGHOST new example.org",
		":alice!u@h SETNAME :Somebody Else",
		":irc.example.net RENAME #chat #renamed :moved",
		":op!u@h KILL alice :bye",
		"@+typing=active :alice!u@h TAGMSG #chat",
	]

	private func makeSession() throws -> TestServerSession {
		let session = makeHistorySession()
		session.userNickname = "me"
		session.environment.settings.showJoinLeave = true
		session.environment.settings.rejoinOnKick = true
		session.environment.settings.autojoinOnInvite = true
		session.environment.settings.displayTypingNotifications = true
		session.enableCapability([
			.eventPlayback, .messageRedaction, .channelRename, .awayNotify, .accountNotify, .changeHost, .setName, .inviteNotify,
		])
		session.supportInfo.processConfigurationData("PREFIX=(ov)@+ CHANMODES=b,k,l,imnpst CASEMAPPING=rfc1459")
		return session
	}

	private func join(_ channel: Conversation, on session: TestServerSession) throws {
		channel.activate()
		try feed([
			":irc.example.net 353 me = #chat :me @op alice bob",
			":irc.example.net 366 me #chat :End",
			":irc.example.net 324 me #chat +nt",
			":irc.example.net 332 me #chat :the topic",
		], to: session)
	}

	private func page(_ lines: [String], target: String = "#chat", type: String = "chathistory") -> [String] {
		let tagged = lines.enumerated().map { index, line in
			let tags = "batch=h;msgid=e\(index);time=\(Self.time)"
			return line.hasPrefix("@") ? "@\(tags);\(line.dropFirst())" : "@\(tags) \(line)"
		}
		return [":irc.example.net BATCH +h \(type) \(target)"] + tagged + [":irc.example.net BATCH -h"]
	}

	private func printed(from index: Int, on session: TestServerSession) -> [ChatLineKind] {
		printedLines(from: index, on: session).compactMap {
			($0["lineType"] as? NSNumber).flatMap { ChatLineKind(rawValue: $0.uintValue) }
		}
	}

	/// Everything a replay must leave as it was.
	private struct State: Equatable {
		let members: [String]
		let modes: String?
		let topic: String?
		let isActive: Bool
		let nickname: String
		let name: String
		let unread: Int
		let dockUnread: Int
		let highlights: Int
		let typing: [String]
		let conversations: Int
		let users: [String]

		@MainActor init(_ channel: Conversation, on session: TestServerSession) {
			members = channel.memberList.map { $0.mark + $0.user.nickname }.sorted()
			modes = channel.modeInfo?.string
			topic = channel.topic
			isActive = channel.isActive
			nickname = session.userNickname
			name = channel.name
			unread = channel.unreadCount
			dockUnread = channel.dockUnreadCount
			highlights = channel.nicknameHighlightCount
			typing = session.typingTracker.typingNicknames(in: channel)
			conversations = session.conversationList.count
			users = ["alice", "bob", "op"].map { name in
				let user = session.findUser(name)
				return "\(name) \(user?.account ?? "") \(user?.address ?? "") \(user?.realName ?? "") \(user?.isAway == true)"
			}
		}
	}

	@Test("A replay of every event draws lines and leaves members, modes, topic and everything else as they were",
	      arguments: ["chathistory", "playback", "znc.in/playback"])
	func replayChangesNothing(type: String) throws {
		let session = try makeSession()
		try withChannel(named: "#chat", on: session) { channel in
			try join(channel, on: session)
			let before = State(channel, on: session)
			#expect(before.members == ["@op", "alice", "bob", "me"])
			let printedBefore = session.printedLines.count
			let sentBefore = session.sentLines.count

			try feed(page(Self.everyEvent + Self.otherChanges, type: type), to: session)

			#expect(printed(from: printedBefore, on: session) == [
				.join, .join, .part, .part, .quit, .kick, .kick, .nick, .nick, .mode, .topic,
			])
			#expect(State(channel, on: session) == before)
			#expect(session.fixture.notifications.posted.isEmpty)
			#expect(session.fixture.notifications.announcements.isEmpty)
			#expect(session.fixture.notifications.playedSounds.isEmpty)
			#expect(session.scheduled.rejoins.isEmpty)
			#expect(session.sentLines.count == sentBefore)
			session.stopAllTimers()
		}
	}

	@Test("A batch too large to hold back changes nothing either")
	func overflowedBatchChangesNothing() throws {
		let session = try makeSession()
		try withChannel(named: "#chat", on: session) { channel in
			try join(channel, on: session)
			let before = State(channel, on: session)
			let lines = page(Self.everyEvent)
			let notices = [String](repeating: "@batch=h :a!u@h AWAY", count: MessageBatch.maximumQueuedEntries)

			try feed([lines[0]] + notices + lines.dropFirst(), to: session)

			#expect(State(channel, on: session) == before)
			#expect(session.scheduled.rejoins.isEmpty)
			session.stopAllTimers()
		}
	}

	@Test("A netsplit repeated inside a page is a list of lines, not a split")
	func nestedNetsplit() throws {
		let session = try makeSession()
		try withChannel(named: "#chat", on: session) { channel in
			try join(channel, on: session)
			let before = State(channel, on: session)
			let printedBefore = session.printedLines.count

			try feed([
				":irc.example.net BATCH +h chathistory #chat",
				"@batch=h :irc.example.net BATCH +n netsplit a.example b.example",
				"@batch=n;time=\(Self.time) :alice!u@h QUIT :a.example b.example",
				":irc.example.net BATCH -n",
				":irc.example.net BATCH -h",
			], to: session)

			#expect(State(channel, on: session) == before)
			#expect(printed(from: printedBefore, on: session) == [.quit])
		}
	}

	@Test("An event is about the conversation the page is of, and a direct one shows only who left and who was renamed")
	func directConversationEvents() throws {
		let session = try makeSession()
		let direct = try #require(session.findConversationOrCreate("alice", isDirect: true))
		defer { TestAppServices.host.scrollback.removeHistory(forView: direct.uniqueIdentifier, forget: true) }
		let printedBefore = session.printedLines.count

		try feed(page(Self.everyEvent, target: "alice"), to: session)

		let lines = printedLines(from: printedBefore, on: session)
		#expect(printed(from: printedBefore, on: session) == [.quit, .nick, .nick])
		#expect(lines.allSatisfy { ($0["channel"] as? Conversation) === direct })
		#expect(session.findConversation("alicia") == nil)
	}

	@Test("The settings, the address book and the rules that hide an event hide it in history")
	func hiddenEvents() throws {
		let session = try makeSession()
		var rule = MessageRule()
		rule.title = "Test"
		rule.events = .userDisconnected
		rule.ignoresContent = true
		rule.action = "/quote PRIVMSG #log :acted"
		let matcher = MessageRuleMatcher { [rule] }
		session.environment.services.messageRules = matcher
		try withChannel(named: "#chat", on: session) { channel in
			try join(channel, on: session)
			let printedBefore = session.printedLines.count
			let sentBefore = session.sentLines.count
			try feed(page([":bob!u@h QUIT :gone", ":bob!u@h JOIN #chat"]), to: session)
			#expect(printed(from: printedBefore, on: session) == [.join])
			#expect(session.sentLines.count == sentBefore)

			session.environment.settings.showJoinLeave = false
			let hiddenFrom = session.printedLines.count
			try feed(page([":bob!u@h PART #chat", ":me!u@h PART #chat", ":op!u@h TOPIC #chat :t"]), to: session)
			#expect(printed(from: hiddenFrom, on: session) == [.part, .topic])
		}
		withExtendedLifetime(matcher) {}
	}

	@Test("An event that is stored already is dropped, by its identifier or by its time, kind and subject")
	func storedEventsAreDropped() throws {
		let session = try makeSession()
		session.linePrintObserver = nil
		try withChannel(named: "#chat", on: session) { channel in
			let view = ChatHistoryRecordingPresentation()
			channel.presentation = view
			try join(channel, on: session)
			let start = view.printed.count
			let live = "@time=\(Self.time)"
			try feed([
				"@msgid=e0;time=\(Self.time) :carol!u@h JOIN #chat",
				"\(live) :bob!u@h NICK bobby",
				"\(live) :bobby!u@h QUIT :gone",
				"\(live) :op!u@h KICK #chat alice :out",
				"\(live) :op!u@h MODE #chat +o carol",
			], to: session)
			let stored = view.printed.dropFirst(start)
			#expect(stored.map(\.eventSubject) == ["carol", "bob", "bobby", "alice", "op +o carol"])
			#expect(stored.first?.messageIdentifier == "e0")
			#expect(stored.allSatisfy { $0.serverTimestamp == nil })
			for line in stored {
				index(line, for: channel)
			}

			try feed([
				":irc.example.net BATCH +h chathistory #chat",
				"@batch=h;msgid=e0;time=\(Self.time) :carol!u@h JOIN #chat",
				"@batch=h;time=\(Self.time) :bob!u@h NICK bobby",
				"@batch=h;msgid=e9;time=\(Self.time) :bobby!u@h QUIT :gone",
				"@batch=h;time=\(Self.time) :op!u@h KICK #chat alice :out",
				"@batch=h;time=\(Self.time) :op!u@h KICK #chat dave :out",
				"@batch=h;time=\(Self.time) :op!u@h MODE #chat +o carol",
				"@batch=h;time=\(Self.time) :op!u@h MODE #chat +v carol",
				"@batch=h;time=2023-11-14T22:00:01.000Z :bob!u@h NICK bobby",
				":irc.example.net BATCH -h",
			], to: session)

			#expect(view.printed.dropFirst(start + 5).map(\.eventSubject) == ["dave", "op +v carol", "bob"])
			session.stopAllTimers()
		}
	}

	@Test("A deletion and a reaction in history reach the stored message, and a rule does not act on them again")
	func redactionsAndReactionsAreKept() async throws {
		let session = try makeSession()
		let channel = try #require(session.findConversationOrCreate("#chat"))
		let scrollback = TestAppServices.host.scrollback
		for identifier in ["kept", "deleted"] {
			let line = chatLine(messageIdentifier: identifier, nickname: "alice", text: identifier, date: Date())
			scrollback.writeNewEntry(line.scrollbackEntry(forView: channel.uniqueIdentifier), for: line)
		}

		try feed(page([
			"@+draft/react=👍;+draft/reply=kept :bob!u@h TAGMSG #chat",
			"@+draft/react=👍;+draft/reply=kept :carol!u@h TAGMSG #chat",
			"@+draft/unreact=👍;+draft/reply=kept :carol!u@h TAGMSG #chat",
			":alice!u@h REDACT #chat deleted :sorry",
		]), to: session)

		let stored = await scrollback
			.fetchOutcome(.newestEntries(forView: channel.uniqueIdentifier, fetchLimit: 10)).entries
			.compactMap { ChatLine(entry: $0) }
		#expect(stored.first { $0.messageIdentifier == "kept" }?.reactions == ["👍": ["bob"]])
		#expect(stored.first { $0.messageIdentifier == "deleted" }?.messageBody.isEmpty == true)
		await scrollback.removeHistory(forView: channel.uniqueIdentifier, forget: true).value
	}

	@Test("Reactions in an older page are on the lines the page hands over")
	func olderPageCarriesReactions() throws {
		let session = try makeSession()
		session.linePrintObserver = nil
		try withChannel(named: "#chat", on: session) { channel in
			let view = HistoryPageRecorder()
			view.viewIdentifier = channel.uniqueIdentifier
			channel.presentation = view
			let request = ServerHistoryRequest(id: UUID(), before: Date(), oldestLineNumber: nil)
			#expect(session.chatHistory.requests.requestPage(request, in: channel))

			try feed([
				":irc.example.net BATCH +h chathistory #chat",
				"@batch=h;msgid=m;time=\(Self.time) :alice!u@h PRIVMSG #chat :hello",
				"@batch=h;time=\(Self.time);+draft/react=👍;+draft/reply=m;draft/chathistory-context :bob!u@h TAGMSG #chat",
				":irc.example.net BATCH -h",
			], to: session)

			#expect(view.pages.map { $0.map(\.reactions) } == [[["👍": ["bob"]]]])
		}
	}

	@Test("Scrolling back goes on past pages whose events are hidden, up to a limit")
	func scrollBackPassesHiddenPages() throws {
		let session = try makeSession()
		session.linePrintObserver = nil
		session.environment.settings.showJoinLeave = false
		try withChannel(named: "#chat", on: session) { channel in
			let view = HistoryPageRecorder()
			channel.presentation = view
			let request = ServerHistoryRequest(id: UUID(), before: Date(), oldestLineNumber: nil)
			@MainActor func answer(_ page: Int, _ line: String) throws {
				try feed([
					":irc.example.net BATCH +h chathistory #chat",
					"@batch=h;time=2023-11-14T22:00:\(60 - page).000Z \(line)",
					":irc.example.net BATCH -h",
				], to: session)
			}

			#expect(session.chatHistory.requests.requestPage(request, in: channel))
			try answer(10, ":bob!u@h JOIN #chat")
			#expect(view.pages.isEmpty)
			#expect(sentLines(of: session).last == "CHATHISTORY BEFORE #chat timestamp=2023-11-14T22:00:50.000Z 100")
			try answer(11, ":bob!u@h PRIVMSG #chat :found")
			#expect(view.pages.map { $0.map(\.messageBody) } == [["found"]])
			#expect(session.chatHistory.requests.isEmpty)

			let sentBefore = session.sentLines.count
			#expect(session.chatHistory.requests.requestPage(request, in: channel))
			for page in 10 ..< 10 + ChatHistoryPolicy.maximumPagingPages {
				try answer(page, ":bob!u@h JOIN #chat")
			}
			#expect(session.sentLines.count == sentBefore + ChatHistoryPolicy.maximumPagingPages)
			#expect(view.pages.last?.isEmpty == true)
			#expect(session.chatHistory.requests.isEmpty)
		}
	}
}

/// Records the pages of older history a conversation's view was handed.
@MainActor
private final class HistoryPageRecorder: ChatItemPresenting {
	private(set) var pages: [[ChatLine]] = []
	let presentationIdentifier = "history-page-recorder"

	func print(_: ChatLine, completionBlock _: PrintedLineCompletion?) {}
	func lastPrintedLine() -> ChatLine? {
		nil
	}

	func setTopic(_: String?) {}
	func mark() {}
	func mark(before _: String) {}
	func mark(at _: Date) {}
	func noteReaction(_ update: ReactionUpdate, toMessageIdentifier identifier: String) {
		guard let view = viewIdentifier else { return }
		TestAppServices.host.scrollback.updateReactions(update, toMessage: identifier, inView: view)
	}

	/// Where the reactions the view is told of are kept, as a transcript does.
	var viewIdentifier: String?

	func prependEarlierChatLines(_ lines: [ChatLine]) {
		pages.append(lines)
	}

	func tearDown(_: ChatItemTeardown) {}
}
