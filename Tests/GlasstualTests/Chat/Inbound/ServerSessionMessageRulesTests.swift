// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What a session does with the rules' answer: one action for each message, and
/// an author described as they were when the message arrived.
@MainActor
@Suite("Message rules on a session")
struct ServerSessionMessageRulesTests {
	/// The session holds its rules weakly, so a test keeps the matcher.
	private struct Setup {
		let session: TestServerSession
		let matcher: MessageRuleMatcher
	}

	private func setup(_ rules: MessageRule...) -> Setup {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.userNickname = "me"
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.forwardsProcessedMessages = true
		session.environment.settings.showJoinLeave = true
		session.supportInfo.processConfigurationData("PREFIX=(ov)@+ CASEMAPPING=rfc1459")
		let matcher = MessageRuleMatcher { rules }
		session.environment.services.messageRules = matcher
		return Setup(session: session, matcher: matcher)
	}

	/// A rule that answers a match with `PRIVMSG #log`.
	private func rule(on events: MessageRuleEvent = [], commands: [String] = []) -> MessageRule {
		var rule = MessageRule()
		rule.title = "Test"
		rule.events = events
		rule.additionalCommands = commands
		rule.action = "/quote PRIVMSG #log :%_senderNickname_%"
		rule.ignoresOperators = false
		return rule
	}

	private func join(_ names: [String], members: String, on session: TestServerSession) throws {
		for name in names {
			try #require(session.findConversationOrCreate(name)).activate()
			try receive(":irc 353 me = \(name) :\(members)", on: session)
		}
	}

	private func receive(_ line: String, on session: TestServerSession) throws {
		try session.processIncomingMessage(#require(Message(line: line, on: session)))
	}

	private func actions(of setup: Setup) -> [String] {
		setup.session.sentLines.compactMap { $0 as? String }.filter { $0.hasPrefix("PRIVMSG #log") }
	}

	private func printedChannels(as kind: ChatLineKind, on session: TestServerSession) -> [String] {
		session.printedLines.compactMap { $0 as? [String: Any] }
			.filter { ($0["lineType"] as? NSNumber)?.uintValue == UInt(kind.rawValue) }
			.compactMap { ($0["channel"] as? Conversation)?.name }
	}

	@Test("An error numeric runs a rule's action once")
	func errorNumericActsOnce() throws {
		let setup = setup(rule(commands: ["401"]))

		try receive(":irc.example.net 401 me ghost :No such nick", on: setup.session)

		#expect(actions(of: setup).count == 1)
	}

	@Test("A rule that ignores operators leaves a departing operator alone")
	func departingOperatorIsStillAnOperator() throws {
		var rule = rule(on: .userLeftChannel)
		rule.ignoresOperators = true
		let setup = setup(rule)
		try join(["#one"], members: "me @alice bob", on: setup.session)

		try receive(":alice!u@h PART #one :bye", on: setup.session)
		#expect(actions(of: setup).isEmpty)

		try receive(":bob!u@h PART #one :bye", on: setup.session)
		#expect(actions(of: setup) == ["PRIVMSG #log :bob"])
	}

	@Test("The user's own nickname change is still the user's own message")
	func ownNicknameChangeIsMine() throws {
		var rule = rule(on: .userChangedNickname)
		rule.isLimitedToMyself = true
		let setup = setup(rule)
		try join(["#one"], members: "me alice", on: setup.session)

		try receive(":alice!u@h NICK alicia", on: setup.session)
		#expect(actions(of: setup).isEmpty)

		try receive(":me!u@h NICK myself", on: setup.session)
		#expect(setup.session.userNickname == "myself")
		#expect(actions(of: setup) == ["PRIVMSG #log :me"])
	}

	@Test("A nickname the server folds to ours is ours")
	func ownNicknameFollowsTheCasemapping() throws {
		var rule = rule(on: .plainTextMessage)
		rule.isLimitedToMyself = true
		let setup = setup(rule)
		setup.session.userNickname = "me[1]"
		try join(["#one"], members: "me[1]", on: setup.session)

		try receive(":ME{1}!u@h PRIVMSG #one :hello", on: setup.session)

		#expect(actions(of: setup).count == 1)
	}

	@Test("Somebody quitting from several channels sets a rule off once and is hidden channel by channel")
	func quitActsOnceAndHidesPerChannel() throws {
		var rule = rule(on: .userDisconnected)
		rule.ignoresContent = true
		rule.destination = .specificItems
		let setup = setup(rule)
		let session = setup.session
		try join(["#one", "#two", "#three"], members: "me alice", on: session)
		var limited = rule
		limited.limitedChannelIDs = try ["#one", "#two"].map { try #require(session.findConversation($0)).uniqueIdentifier }
		let matcher = MessageRuleMatcher { [limited] }
		session.environment.services.messageRules = matcher

		try receive(":alice!u@h QUIT :gone", on: session)

		#expect(actions(of: setup) == ["PRIVMSG #log :alice"])
		#expect(printedChannels(as: .quit, on: session) == ["#three"])
		withExtendedLifetime(matcher) {}
	}

	@Test("Flood control holds back a second action")
	func floodControlLimitsActions() throws {
		var rule = rule(on: .plainTextMessage)
		rule.actionFloodControlInterval = 3600
		let setup = setup(rule)
		try join(["#one"], members: "me alice", on: setup.session)

		try receive(":alice!u@h PRIVMSG #one :first", on: setup.session)
		try receive(":alice!u@h PRIVMSG #one :second", on: setup.session)

		#expect(actions(of: setup).count == 1)
	}
}
