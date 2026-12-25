// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Incoming message")
struct MessageTests {
	@Test("The message identifier and account are lifted out of the tags")
	func parsesMessageIdentifierAndAccount() throws {
		let message = try #require(Message(line: "@msgid=63E1033A0;account=alice :alice!a@h PRIVMSG #c :hi"))

		#expect(message.messageIdentifier == "63E1033A0")
		#expect(message.senderAccount == "alice")

		let plain = try #require(Message(line: ":alice!a@h PRIVMSG #c :hi"))

		#expect(plain.messageIdentifier == nil)
		#expect(plain.senderAccount == nil)
	}

	@Test("An empty tag section, an empty prefix, or an empty line does not parse")
	func emptyTagSectionFailsToParse() {
		#expect(Message(line: "@ PING :x") == nil)
		#expect(Message(line: ": PING :x") == nil)
		#expect(Message(line: "") == nil)
	}

	@Test("Parameter accessors read past the end without trapping")
	func parameterAccessorsAreBounded() throws {
		let message = try #require(Message(line: "PING :token"))

		#expect(message.param(at: 0) == "token")
		#expect(message.param(at: 9) == "")
		#expect(message.sequence(9) == "")
		#expect(message.params.count == 1)
	}

	/// A rewrite starts from a copy, and both spellings of the command move
	/// together so a handler matching on the typed one sees the change.
	@Test("Rewriting a copy leaves the line it came from alone")
	func rewritingACopyLeavesTheOriginalAlone() throws {
		let message = try #require(Message(line: ":n!u@h PRIVMSG #c :hi"))
		var rewritten = message
		rewritten.rewrite(as: .notice)
		rewritten.params = ["#c", "rewritten"]
		rewritten.sender = Prefix.server(name: "other")

		#expect(rewritten.command == "NOTICE")
		#expect(rewritten.remoteCommand == .notice)
		#expect(rewritten.sender.isServer)
		#expect(message.command == "PRIVMSG")
		#expect(message.remoteCommand == .privmsg)
		#expect(message.params == ["#c", "hi"])
		#expect(message.sender.nickname == "n")
	}

	/// The parsing context is the whole of what the connection contributes, so a
	/// line reads the same against a value as it does against a live session.
	@Test("A parsing context stands in for the session the line arrived on")
	func aContextStandsInForTheSession() throws {
		let context = MessageParsingContext(
			serverAddress: "irc.example.net",
			maximumNicknameLength: 9,
			serverTimeEnabled: true
		)
		let message = try #require(
			Message(line: "@time=2024-01-02T03:04:05.000Z NOTICE * :hello", context: context)
		)

		#expect(message.senderNickname == "irc.example.net")
		#expect(message.sender.isServer)
		#expect(message.hasServerTime)
		#expect(message.receivedAt == Date(timeIntervalSince1970: 1_704_164_645))

		let longNickname = String(repeating: "u", count: 12)
		let overlong = try #require(Message(line: ":\(longNickname)!u@h PRIVMSG #c :hi", context: context))

		#expect(overlong.sender.isServer)
	}
}
