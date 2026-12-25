// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What a rule decides about one arriving line: which conversations it applies
/// to, which senders it exempts, and whether the line is still printed.
@MainActor
@Suite("Message rule matching")
struct MessageRuleMatchingTests {
	private func engine(_ rules: MessageRule...) -> MessageRuleMatcher {
		MessageRuleMatcher { rules }
	}

	private func rule(matching pattern: String) -> MessageRule {
		var rule = MessageRule()
		rule.title = "Test"
		rule.match = pattern
		rule.ignoresContent = true
		rule.ignoresOperators = false
		return rule
	}

	private func channel(_ name: String, on session: TestServerSession) throws -> Conversation {
		let channel = try #require(session.findConversationOrCreate(name))
		channel.activate()
		return channel
	}

	private func receive(_ line: String, on session: TestServerSession) throws {
		let message = try #require(Message(line: line, on: session))
		session.receiveNumericReply(message)
	}

	private func shouldPrint(
		_ text: String,
		from sender: Prefix = Prefix.user(.init(nickname: "alice", username: "user", address: "host",
		                                        hostmask: "alice!user@host")),
		in destination: Conversation?,
		on session: TestServerSession,
		using engine: MessageRuleMatcher
	) -> Bool {
		engine.evaluate(
			subject(text, from: sender, membership: destination?.findMember(sender.nickname).map { .init($0) }, in: destination),
			onSession: session
		).hidesMessage == false
	}

	private func subject(
		_ text: String?,
		as kind: MessageRuleSubject.Kind = .line(.privateMessage),
		from sender: Prefix = .user(.init(nickname: "alice", hostmask: "alice!user@host")),
		isMyself: Bool = false,
		membership: MessageRuleSubject.Membership? = nil,
		in destination: Conversation?
	) -> MessageRuleSubject {
		MessageRuleSubject(
			kind: kind,
			text: text,
			author: sender,
			authorIsMyself: isMyself,
			authorMembership: membership,
			destination: destination,
			parameters: []
		)
	}

	@Test("A matching rule that hides content stops the line, and anything else prints")
	func matchingRuleHidesTheLine() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		let engine = engine(rule(matching: "spoiler"))

		#expect(shouldPrint("a spoiler here", in: chat, on: session, using: engine) == false)
		#expect(shouldPrint("nothing to hide", in: chat, on: session, using: engine))
	}

	@Test("A rule limited to channels leaves a private message alone")
	func ruleLimitedToChannelsIgnoresAQuery() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		let query = try #require(session.findConversationOrCreate("alice", isDirect: true))
		var rule = rule(matching: "spoiler")
		rule.destination = .channels
		let engine = engine(rule)

		#expect(shouldPrint("a spoiler here", in: chat, on: session, using: engine) == false)
		#expect(shouldPrint("a spoiler here", in: query, on: session, using: engine))
	}

	@Test("A rule limited to named conversations matches only those")
	func ruleLimitedToNamedConversationsMatchesOnlyThose() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		let other = try channel("#other", on: session)
		var rule = rule(matching: "spoiler")
		rule.destination = .specificItems
		rule.limitedChannelIDs = [chat.uniqueIdentifier]
		let engine = engine(rule)

		#expect(shouldPrint("a spoiler here", in: chat, on: session, using: engine) == false)
		#expect(shouldPrint("a spoiler here", in: other, on: session, using: engine))
	}

	@Test("A rule that ignores operators leaves an operator's line alone")
	func ruleThatIgnoresOperatorsExemptsThem() throws {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.supportInfo.processConfigurationData("PREFIX=(ov)@+")
		let chat = try channel("#chat", on: session)
		try receive(":irc.example.net 353 me = #chat :@alice bob", on: session)
		var rule = rule(matching: "spoiler")
		rule.ignoresOperators = true
		let engine = engine(rule)
		let bob = Prefix.user(.init(nickname: "bob", username: "user", address: "host", hostmask: "bob!user@host"))

		#expect(shouldPrint("a spoiler here", in: chat, on: session, using: engine))
		#expect(shouldPrint("a spoiler here", from: bob, in: chat, on: session, using: engine) == false)
	}

	@Test("A rule that matches on the sender reads the sender's hostmask")
	func ruleMatchesOnTheSenderHostmask() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		var rule = rule(matching: "")
		rule.senderMatch = "@host"
		let engine = engine(rule)
		let elsewhere = Prefix.user(.init(nickname: "bob", username: "user", address: "other",
		                                  hostmask: "bob!user@other"))

		#expect(shouldPrint("anything", in: chat, on: session, using: engine) == false)
		#expect(shouldPrint("anything", from: elsewhere, in: chat, on: session, using: engine))
	}

	/// A rule may act on a line without hiding it, which is what the flood
	/// control and the action log are for.
	@Test("A matching rule that keeps content still prints the line")
	func matchingRuleThatKeepsContentStillPrints() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		var rule = rule(matching: "spoiler")
		rule.ignoresContent = false
		let engine = engine(rule)

		#expect(shouldPrint("a spoiler here", in: chat, on: session, using: engine))
	}

	@Test("A command rule reads the events it was told to watch")
	func commandRuleReadsItsEvents() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		var rule = MessageRule()
		rule.title = "Quiet joins"
		rule.events = [.userJoinedChannel]
		rule.ignoresContent = true
		rule.ignoresOperators = false
		let engine = engine(rule)

		#expect(engine.evaluate(subject(nil, as: .command("JOIN"), in: chat), onSession: session).hidesMessage)
		#expect(engine.evaluate(subject(nil, as: .command("PART"), in: chat), onSession: session) == .none)
	}

	@Test("The author's standing in the channel is read from the message, not from the member list")
	func standingComesFromTheMessage() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		let now = Date().timeIntervalSince1970
		var ignoringOperators = rule(matching: "")
		ignoringOperators.ignoresOperators = true
		var newcomersOnly = rule(matching: "")
		newcomersOnly.ageLimit = 60
		newcomersOnly.ageComparator = .lessThan

		func hides(_ rule: MessageRule, _ ranks: UserRank, joined: TimeInterval) -> Bool {
			engine(rule).evaluate(
				subject("bye", membership: .init(ranks: ranks, creationTime: joined), in: chat),
				onSession: session
			).hidesMessage
		}

		#expect(chat.findMember("alice") == nil)
		#expect(hides(ignoringOperators, .normalOperator, joined: now) == false)
		#expect(hides(ignoringOperators, [], joined: now))
		#expect(hides(newcomersOnly, [], joined: now))
		#expect(hides(newcomersOnly, [], joined: now - 3600) == false)
	}

	@Test("A rule limited to the user's own messages goes by the session's word for whose they are")
	func ownMessagesAreTheSessionsToName() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		var rule = rule(matching: "")
		rule.isLimitedToMyself = true
		let engine = engine(rule)

		#expect(engine.evaluate(subject("hi", isMyself: true, in: chat), onSession: session).hidesMessage)
		#expect(engine.evaluate(subject("hi", in: chat), onSession: session).hidesMessage == false)
	}

	@Test("Asking what a rule makes of a message does not count against its flood control")
	func evaluatingClaimsNothing() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)
		var rule = rule(matching: "spoiler")
		rule.action = "/msg #ops %_senderNickname_% said %_originalMessage_%"
		rule.actionFloodControlInterval = 3600
		let engine = engine(rule)
		let subject = subject("a spoiler", in: chat)

		let first = engine.evaluate(subject, onSession: session)
		#expect(first.ruleID == rule.id)
		#expect(first.commands == ["msg #ops alice said a spoiler"])
		#expect(engine.evaluate(subject, onSession: session) == first)

		#expect(engine.claimAction(ruleID: rule.id))
		#expect(engine.claimAction(ruleID: rule.id) == false)
	}

	@Test("Formatting inside a word does not hide it from a pattern")
	func patternsReadTextWithoutFormatting() throws {
		let session = TestServerSession()
		let chat = try channel("#chat", on: session)

		#expect(shouldPrint("a spo\u{2}il\u{2}er", in: chat, on: session, using: engine(rule(matching: "spoiler"))) == false)
	}

	/// The rule list is the one payload a pane, the engine and the import
	/// repair all name, so the name is pinned here as well as declared once.
	@Test("The rule list is stored under its declared name")
	func ruleListIsStoredUnderItsDeclaredName() {
		#expect(SettingsKeys.Rules.messageRules.name == "Rules -> Message Rules")
	}
}
