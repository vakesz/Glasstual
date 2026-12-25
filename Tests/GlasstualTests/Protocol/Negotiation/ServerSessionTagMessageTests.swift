// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Server session tag messages")
struct ServerSessionTagMessageTests {
	private func message(_ line: String, on session: ServerSession) throws -> Message {
		try #require(Message(line: line, on: session))
	}

	private func sentLines(of session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	@Test("A tag message is only sent once message tags are negotiated")
	func tagMessageIsOnlySentWithMessageTagsEnabled() {
		let session = TestServerSession()
		let typing = ["+typing": "active"]

		#expect(session.sendTagMessage(typing, toTarget: "#c") == false)
		#expect(session.sentLines.count == 0)

		session.enableCapability(.messageTags)

		#expect(session.sendTagMessage(typing, toTarget: "#c"))
		#expect(sentLines(of: session) == ["@+typing=active TAGMSG #c"])
		#expect(session.sendTagMessage([:], toTarget: "#c") == false)
	}

	/// `CLIENTTAGDENY` names the client-only tags the server will not relay; a
	/// TAGMSG made of one is not sent, and a command keeps only the tags left.
	@Test("A client-only tag the server denies is not sent", arguments: [
		"CLIENTTAGDENY=typing",
		"CLIENTTAGDENY=*,-draft/reply",
	])
	func deniedClientTagsAreNotSent(denyToken: String) {
		let session = TestServerSession()
		session.enableCapability(.messageTags)
		session.supportInfo.processConfigurationData(denyToken)

		#expect(session.sendTagMessage(["+typing": "active"], toTarget: "#c") == false)
		#expect(session.sendTagMessage(["+typing": "active", "+draft/reply": "abc"], toTarget: "#c") == false)
		#expect(session.sentLines.count == 0)

		session.sendCommand(.privmsg, arguments: ["#c", "hello"], tags: ["+typing": "active", "+draft/reply": "abc"])

		#expect(sentLines(of: session) == ["@+draft/reply=abc PRIVMSG #c :hello"])
	}

	@Test("Typing notifications are unavailable where the server denies the typing tag")
	func typingNotificationsFollowClientTagDeny() throws {
		let session = TestServerSession()
		session.environment.settings.sendTypingNotifications = true
		session.markAsLoggedIn()
		session.enableCapability(.messageTags)
		let channel = try #require(session.findConversationOrCreate("#c"))
		channel.activate()

		#expect(session.typingSender.isAvailable(in: channel))

		session.supportInfo.processConfigurationData("CLIENTTAGDENY=typing")

		#expect(session.typingSender.isAvailable(in: channel) == false)
	}

	@Test("Tags are dropped from a command until message tags are negotiated")
	func tagsAreDroppedFromCommandsWithoutMessageTags() {
		let session = TestServerSession()

		session.sendCommand(.privmsg, arguments: ["#c", "hello"], tags: ["+draft/reply": "abc"])
		#expect(sentLines(of: session) == ["PRIVMSG #c :hello"])

		session.enableCapability(.messageTags)
		session.sendCommand(.privmsg, arguments: ["#c", "hello"], tags: ["+draft/reply": "abc"])

		#expect(sentLines(of: session).last == "@+draft/reply=abc PRIVMSG #c :hello")
	}

	@Test("A received tag message carrying no client-only tag prints nothing")
	func receivedTagMessageWithoutClientTagsIsIgnored() throws {
		let session = TestServerSession()

		try session.receiveTagMessage(message("@msgid=1 :a!u@h TAGMSG #c", on: session))
		try session.receiveTagMessage(message("@+typing=active;msgid=2 :a!u@h TAGMSG #c", on: session))

		#expect(session.printedLines.count == 0)
	}
}
