// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Behaviour corpus for numeric reply filtering and routing, the nickname retry
/// ladder, and the WHOX request.
@MainActor
struct ServerNumericReplyCorpusTests {
	/// Replies whose text the session rewrites are printed even when a rule
	/// or filter would otherwise swallow them.
	@Test(arguments: [ServerNumeric.umodeis, .channelmodeis, .topic, .topicwhotime])
	func specialFilteringCoversModeAndTopicReplies(numeric: ServerNumeric) {
		#expect(numeric.requiresSpecialFiltering)
	}

	@Test(arguments: [ServerNumeric.welcome, .isupport, .namereply, .endofnames, .nosuchnick, .nomotd,
	                  .nicknameinuse, .loggedin])
	func specialFilteringCoversNothingElse(numeric: ServerNumeric) {
		#expect(numeric.requiresSpecialFiltering == false)
	}

	/// Every numeric a handler answers names its group, and the routing switch
	/// in `receiveNumericReply` is what turns that into the call.
	@Test
	func groupedNumericsAreRoutedToExactlyOneHandler() {
		#expect(ServerNumeric.welcome.group == .connection)
		#expect(ServerNumeric.whoisuser.group == .whois)
		#expect(ServerNumeric.namereply.group == .channel)
		#expect(ServerNumeric.mononline.group == .presence)
		#expect(ServerNumeric.saslsuccess.group == .authentication)
		#expect(ServerNumeric.whoiskeyvalue.group == .whois)
		for numeric in [ServerNumeric.keyvalue, .keynotset, .metadatasubok, .metadataunsubok, .metadatasubs,
		                .metadatasynclater]
		{
			#expect(numeric.group == .metadata)
			#expect(ServerNumeric.isErrorReply(numeric.rawValue) == false)
		}

		/* A numeric no handler claims takes the generic reply path. */
		#expect(ServerNumeric.tryagain.group == nil)
	}

	// MARK: - Nickname retry ladder

	nonisolated struct AlternateCase: Sendable {
		let attempt: UInt
		let nicknames: [String]
		let chosen: String?

		init(_ attempt: UInt, _ nicknames: [String], _ chosen: String?) {
			self.attempt = attempt
			self.nicknames = nicknames
			self.chosen = chosen
		}
	}

	/// Configured alternates are used in order, once each.
	@Test(arguments: [
		AlternateCase(0, ["alt1", "alt2"], "alt1"),
		AlternateCase(1, ["alt1", "alt2"], "alt2"),
		AlternateCase(2, ["alt1", "alt2"], nil),
		AlternateCase(0, [], nil),
		AlternateCase(5, ["only"], nil),
	])
	func walksTheAlternateNicknameList(testCase: AlternateCase) {
		#expect(NicknameRetryPolicy.alternate(at: testCase.attempt, from: testCase.nicknames) == testCase.chosen)
	}

	nonisolated struct PaddingCase: Sendable {
		let nickname: String?
		let maximumLength: UInt
		let padded: String

		init(_ nickname: String?, maximumLength: UInt, padded: String) {
			self.nickname = nickname
			self.maximumLength = maximumLength
			self.padded = padded
		}
	}

	/// Once the alternates run out the nickname grows an underscore, and once
	/// it hits the length limit the underscores eat the tail.
	@Test(arguments: [
		PaddingCase("nick", maximumLength: 31, padded: "nick_"),
		PaddingCase("nick", maximumLength: 5, padded: "nick_"),
		PaddingCase("abcde", maximumLength: 5, padded: "abcd_"),
		PaddingCase("abcd_", maximumLength: 5, padded: "abc__"),
		PaddingCase("abc__", maximumLength: 5, padded: "ab___"),
		/* Nothing left to pad: fall back to the always-legal nickname. */
		PaddingCase("_____", maximumLength: 5, padded: "0"),
		PaddingCase(nil, maximumLength: 31, padded: "0"),
	])
	func padsNicknamesTowardsTheLengthLimit(testCase: PaddingCase) {
		#expect(
			NicknameRetryPolicy.padded(testCase.nickname, maximumLength: testCase.maximumLength)
				== testCase.padded
		)
	}

	/** The retry padded to a hardcoded 31 whatever the server said, so on a
	 network with a shorter `NICKLEN` every retry drew another 432 until the
	 nickname was nothing but underscores. */
	@Test
	func aRetriedNicknameIsPaddedToTheAdvertisedNicknameLength() {
		let session = TestServerSession(configDictionary: ["nickname": "abcdefghi", "username": "abcdefghi"])

		session.supportInfo.processConfigurationData("NICKLEN=9")
		session.setConnectionTransportForTesting(.connected)
		session.registration.nicknameRetry.sentNickname = "abcdefghi"
		session.tryAnotherNickname()

		#expect(session.registration.nicknameRetry.sentNickname == "abcdefgh_")
	}
}

/// When a WHOX request is sent and what it asks for.
@MainActor
struct WHOXCorpusTests {
	private static func loggedInSession(supporting configuration: String?) -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.markAsLoggedIn()

		if let configuration {
			session.supportInfo.processConfigurationData(configuration)
		}

		return session
	}

	private static func sentLines(of session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	@Test
	func requestsWhoxFieldsWhenTheServerAdvertisesIt() {
		let session = Self.loggedInSession(supporting: "WHOX")

		session.presence.who.send(toChannelNamed: "#chat")

		#expect(Self.sentLines(of: session) == ["WHO #chat %tcuhnfar,152"])
	}

	@Test
	func fallsBackToPlainWhoWithoutWhox() {
		let session = Self.loggedInSession(supporting: nil)

		session.presence.who.send(toChannelNamed: "#chat")

		#expect(Self.sentLines(of: session) == ["WHO #chat"])
	}

	@Test
	func sendsNothingBeforeLogin() {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])

		session.presence.who.send(toChannelNamed: "#chat")

		#expect(Self.sentLines(of: session).isEmpty)
	}

	@Test
	func sendsNothingForAnEmptyChannelName() {
		let session = Self.loggedInSession(supporting: "WHOX")

		session.presence.who.send(toChannelNamed: "")

		#expect(Self.sentLines(of: session).isEmpty)
	}
}
