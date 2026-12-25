// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Sending message arguments")
struct SendingMessageEmptyArgumentTests {
	/// Skipping an empty middle argument moved every later one up a place, and
	/// one holding a space or opening with a colon went out as a different
	/// number of parameters. Neither has a wire spelling, so both are refused.
	@Test("A malformed argument before the last is refused rather than sent shifted", arguments: [
		(arguments: ["#chat", "", "+o", "nick"], index: 1),
		(arguments: ["#chat two", "+o", "nick"], index: 0),
		(arguments: ["#chat", ":+o", "nick"], index: 1),
	])
	func malformedMiddleArgumentIsRefused(arguments: [String], index: Int) {
		#expect(throws: SendingMessage.ArgumentError.malformedMiddleArgument(index: index)) {
			try SendingMessage.string(command: .mode, arguments: arguments)
		}
	}

	/// `/nick :foo` used to trip a debug assertion: the last argument opens
	/// with a colon on a command that declares no trailing parameter.
	@Test("A last argument that opens with a colon is sent as the trailing parameter whatever the command")
	func colonLastArgumentOnAnyCommandIsTrailing() throws {
		#expect(try SendingMessage.string(command: .nick, arguments: [":foo"]) == "NICK ::foo")
		#expect(try SendingMessage.string(command: .mode, arguments: ["#chat", "+b", "a b"]) == "MODE #chat +b :a b")
	}

	@Test("A refused argument list sends nothing and says so")
	func refusedArgumentsSendNothing() {
		let session = TestServerSession(configDictionary: ["nickname": "me"])
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()

		session.send(.mode, arguments: ["#chat", "", "nick"])

		#expect(session.sentLines.count == 0)
		let bodies = session.printedLines.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(bodies.contains(String(localized: .IRC.oneOrMoreArgumentsAreNot)))
	}

	@Test("A command with no arguments at all writes no colon")
	func noArgumentsWritesNoColon() throws {
		#expect(try SendingMessage.string(command: .away, arguments: []) == "AWAY")
		#expect(try SendingMessage.string(command: .away, arguments: nil) == "AWAY")
	}
}
