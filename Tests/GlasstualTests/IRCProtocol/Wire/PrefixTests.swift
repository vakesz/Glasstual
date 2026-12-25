// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("IRC prefix")
struct PrefixTests {
	/// A server name carries a dot, which the nickname grammar has no room for,
	/// so the two stay apart.
	@Test("A dotted prefix with no host is still a server")
	func dottedPrefixWithoutAHostIsAServer() throws {
		let message = try #require(Message(line: ":services. NOTICE me :hello"))

		#expect(message.sender.isServer)
		#expect(message.sender.nickname == "services.")
	}

	/** A "!" can only be in a user's prefix, so a username the hostmask grammar
	 refuses does not turn the sender into the server. The person is still named
	 by what precedes the "!", with no username, and the wire spelling is kept. */
	@Test("A hostmask whose username is unusable still names its user", arguments: [
		("nick!us!er@host.test", "host.test"),
		("nick!\(String(repeating: "u", count: 41))@host.test", "host.test"),
		("nick!us@er@host.test", nil),
	])
	func unusableUsernameStillNamesItsUser(prefix: String, address: String?) throws {
		let message = try #require(Message(line: ":\(prefix) PRIVMSG #chan :hi"))

		#expect(message.sender.isServer == false)
		#expect(message.sender.nickname == "nick")
		#expect(message.sender.username == nil)
		#expect(message.sender.address == address)
		#expect(message.sender.hostmask == prefix)
	}

	/// The sender being the server is what makes a NOTICE count as services', so
	/// a refused username must not make one.
	@Test("A NOTICE from a refused-username prefix is not a services notice")
	func refusedUsernameNoticeIsNotFromServices() throws {
		let message = try #require(Message(line: ":NickServ!us!er@host.test NOTICE me :You are now identified"))

		#expect(ServiceNoticePolicy.noticeIsFromServices(
			senderIsServer: message.sender.isServer,
			senderAddress: message.sender.address,
			serverAddress: "irc.example.net"
		) == false)
	}

	@Test("A nickname the grammar refuses before the bang is still unparsed")
	func invalidNicknameBeforeTheBangStaysAServer() throws {
		let message = try #require(Message(line: ":ni@ck!us!er@host.test PRIVMSG #chan :hi"))

		#expect(message.sender.isServer)
	}
}

@MainActor
@Suite("Prefix shapes")
struct PrefixShapeTests {
	@Test("A server prefix carries only its name")
	func serverCarriesItsName() throws {
		let message = try #require(Message(line: ":irc.example.com 001 me :hi"))

		#expect(message.sender == .server(name: "irc.example.com"))
		#expect(message.sender.hostmask == "irc.example.com")
		#expect(message.sender.username == nil)
		#expect(message.sender.address == nil)
	}

	@Test("A hostmask with an empty username keeps its wire spelling")
	func emptyUsernameKeepsRawHostmask() throws {
		let message = try #require(Message(line: ":alice!@example.org PRIVMSG #chan :hello"))

		#expect(message.sender == .user(.init(nickname: "alice", address: "example.org", hostmask: "alice!@example.org")))
	}

	@Test("A line with no prefix is attributed to the named server")
	func missingPrefixIsTheServer() throws {
		var context = MessageParsingContext.none
		context.serverAddress = "irc.example.net"
		let message = try #require(Message(line: "PING :x", context: context))

		#expect(message.sender == .server(name: "irc.example.net"))
	}
}
