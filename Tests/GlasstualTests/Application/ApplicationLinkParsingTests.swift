// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The `irc://` shapes a user actually pastes: an address in brackets with a
/// port, a channel behind a fragment, a channel that arrives percent-encoded,
/// a channel key, and the flags that may end the list.
@Suite("Application link parsing")
struct ApplicationLinkParsingTests {
	private func link(_ location: String) -> IRCLink? {
		guard case let .connect(link) = ApplicationLink.parse(location) else { return nil }
		return link
	}

	@Test("A bracketed IPv6 loopback keeps its explicit port")
	func loopbackWithPort() throws {
		let link = try #require(link("ircs://[::1]:6697/%23chat"))

		#expect(link.host == "::1")
		#expect(link.port == 6697)
		#expect(link.isSecure)
		#expect(link.target == .channels(["#chat"]))
	}

	@Test("A bracketed IPv6 address without a port takes the scheme's default")
	func loopbackWithoutPort() throws {
		let plain = try #require(link("irc://[::1]/chat"))
		#expect(plain.port == ConnectionDefaults.serverPort)
		#expect(plain.isSecure == false)

		let secured = try #require(link("ircs://[::1]/chat"))
		#expect(secured.port == ConnectionDefaults.serverPortSecure)
	}

	@Test("A channel written as a fragment names the same channel as a path")
	func fragmentChannels() throws {
		let fragment = try #require(link("irc://irc.example.test/#chat"))
		let path = try #require(link("irc://irc.example.test/%23chat"))

		#expect(fragment.target == .channels(["#chat"]))
		#expect(fragment == path)
	}

	@Test("A channel key is carried for the first channel")
	func channelKeyIsCarried() throws {
		let link = try #require(link("irc://irc.example.test/chat,other?key=s%23cret"))

		#expect(link.channelKey == "s#cret")
		#expect(link.needsChannelKey == false)
		let request = link.connectionRequest()
		#expect(request.channels == ["#chat", "#other"])
		#expect(request.channelKey == "s#cret")
	}

	@Test("A query that is not exactly one usable key refuses the link", arguments: [
		"irc://irc.example.test/chat?key", "irc://irc.example.test/chat?key=",
		"irc://irc.example.test/chat?key=a%20b", "irc://irc.example.test/chat?key=a%2Cb",
		"irc://irc.example.test/chat?key=a&other=b", "irc://irc.example.test/chat?other=a",
		"irc://irc.example.test/?key=secret", "irc://irc.example.test/alice,isuser?key=secret",
	])
	func otherQueriesAreRefused(location: String) {
		#expect(ApplicationLink.parse(location) == nil)
	}

	@Test("needssl upgrades a bracketed address without touching its port", arguments: ["needssl", "NEEDSSL"])
	func needsSecureUpgradeKeepsPort(flag: String) throws {
		let link = try #require(link("irc://[::1]:6669/chat,\(flag)"))

		#expect(link.host == "::1")
		#expect(link.port == 6669)
		#expect(link.isSecure)
		#expect(link.target == .channels(["#chat"]))
	}

	@Test("The flags for a secret say what has to be asked for")
	func secretFlags() throws {
		let link = try #require(link("irc://irc.example.test/chat,NeedKey,needpass"))
		#expect(link.target == .channels(["#chat"]))
		#expect(link.needsChannelKey)
		#expect(link.needsServerPassword)

		/* A key in the link is the one `needkey` would ask for. */
		#expect(try #require(self.link("irc://irc.example.test/chat,needkey?key=secret")).needsChannelKey == false)
		/* A key belongs to a channel. */
		#expect(ApplicationLink.parse("irc://irc.example.test/needkey") == nil)
	}

	@Test("isuser names one person, and the host flags change nothing")
	func entityFlags() throws {
		let user = try #require(link("irc://irc.example.test/alice,isuser"))
		#expect(user.target == .user("alice"))
		#expect(user.connectionRequest().nickname == "alice")
		#expect(user.connectionRequest().channels.isEmpty)

		#expect(link("irc://irc.example.test/chat,isserver") == link("irc://irc.example.test/chat"))
		#expect(link("irc://irc.example.test/chat,isnetwork,ischannel") == link("irc://irc.example.test/chat"))
		#expect(try #require(link("irc://irc.example.test/isserver")).target == .server)
	}

	@Test("A person is one plain nickname", arguments: [
		"irc://irc.example.test/isuser", "irc://irc.example.test/a,b,isuser",
		"irc://irc.example.test/%23chat,isuser", "irc://irc.example.test/alice,isuser,ischannel",
		"irc://irc.example.test/alice%20b,isuser", "irc://irc.example.test/alice%21user,isuser",
	])
	func unusableNicknamesAreRefused(location: String) {
		#expect(ApplicationLink.parse(location) == nil)
	}

	/// A link a conversation shows may be written by anyone, so the ones that
	/// reveal a folder or connect are asked about, and the ones that only
	/// navigate inside the app are not.
	@Test("Only application links that reveal or connect need confirming", arguments: [
		("glasstual://application-support-folder", true),
		("glasstual://custom-scripts-folder", true),
		("glasstual://diagnostic-reports-folder", true),
		("glasstual://support-channel", true),
		("glasstual://testing-channel", true),
		("glasstual://acknowledgements", false),
		("glasstual://goto/ABC", false),
		("glasstual://nothing-by-this-name", false),
		("https://example.test/", false),
		("glasstual:malformed", false),
	] as [(String, Bool)])
	func confirmationIsForRevealAndConnect(location: String, expected: Bool) throws {
		let url = try #require(URL(string: location))

		#expect(ApplicationLink.requiresConfirmation(url) == expected)
	}
}
