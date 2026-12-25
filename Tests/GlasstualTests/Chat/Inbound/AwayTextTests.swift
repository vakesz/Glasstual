// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What people say when they go away, kept from `away-notify` and 301.
@MainActor
@Suite("Away text")
struct AwayTextTests {
	private func awaySession() throws -> TestServerSession {
		try makeMetadataSession(offer: "batch away-notify")
	}

	private func printedAwayReplies(_ session: TestServerSession) -> Int {
		session.printedLines.compactMap { $0 as? [String: Any] }.count { $0["command"] as? String == "301" }
	}

	@Test("away-notify keeps the text without its formatting, and a return clears it")
	func awayNotify() throws {
		let session = try awaySession()

		try session.receive(":peer!p@host AWAY :\u{02}Out\u{02}  to \u{202E}lunch")
		#expect(session.findUser("peer")?.isAway == true)
		#expect(session.findUser("peer")?.awayText == "Out to lunch")

		try session.receive(":peer!p@host AWAY")
		#expect(session.findUser("peer")?.isAway == false)
		#expect(session.findUser("peer")?.awayText == nil)
	}

	@Test("A long text is cut at 400 characters")
	func lengthLimit() {
		let text = User.awayText(fromWireValue: String(repeating: "x", count: 500))

		#expect(text?.count == 400)
		#expect(text?.hasSuffix("…") == true)
	}

	@Test("A 301 is kept, and printed again only when the text changes")
	func unchangedReplyPrintsOnce() throws {
		let session = try awaySession()

		try session.receive(":irc.example.net 301 ada peer :At lunch")
		try session.receive(":irc.example.net 301 ada peer :At lunch")
		#expect(session.findUser("peer")?.awayText == "At lunch")
		#expect(printedAwayReplies(session) == 1)

		try session.receive(":irc.example.net 301 ada peer :In a meeting")
		#expect(session.findUser("peer")?.awayText == "In a meeting")
		#expect(printedAwayReplies(session) == 2)
	}

	@Test("After a return, the same text is news again")
	func returnMakesItNews() throws {
		let session = try awaySession()

		try session.receive(":irc.example.net 301 ada peer :At lunch")
		try session.receive(":peer!p@host AWAY")
		try session.receive(":irc.example.net 301 ada peer :At lunch")

		#expect(printedAwayReplies(session) == 2)
	}

	@Test("A quit and a disconnect forget the text")
	func leavingClears() throws {
		let session = try awaySession()
		try session.receive(":peer!p@host AWAY :Lunch")
		try session.receive(":spoof!s@host AWAY :Lunch")

		try session.receive(":peer!p@host QUIT :Bye")
		#expect(session.findUser("peer")?.awayText == nil)

		session.resetAllPropertyValues()
		#expect(session.findUser("spoof")?.awayText == nil)
	}
}
