// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The command line the user types is parsed once, into a command index entry
/// and a cursor over the arguments. These pin the parsing and the
/// developer-mode flag that gates dispatch.
@MainActor
struct UserCommandTests {
	/** A QUIT typed before registration finishes has to unwind the session, not
	 just set a flag.

	 The session is given a real `Connection` so the teardown runs all the way
	 through: a connection that never opened closes at once, and the session
	 hears its own disconnect back. A fixture with no socket at all would stop
	 the quit half way and could not show the flags unwinding. */
	@Test("Typed QUIT cancels a connecting session", arguments: ["QUIT", "QUIT leaving"])
	func quitWhileConnecting(_ command: String) {
		let session = TestServerSession()
		let connection = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = connection
		session.setConnectionTransportForTesting(.connecting)
		session.autoConnect(withDelay: 60, afterWakeUp: false)
		let scheduled = session.scheduled.connection

		session.sendCommand(command, completeTarget: false, target: nil)

		#expect(scheduled?.isCancelled == true)
		#expect(session.scheduled.connection == nil)
		#expect(session.sentLines.count == 0)
		/* The connection reported the disconnect back, so the session is over
		 rather than stuck mid-quit: `isQuitting` is cleared with the rest. */
		#expect(session.socket == nil)
		#expect(session.isQuitting == false)
		#expect(session.isDisconnecting == false)
		#expect(session.isConnecting == false)
		#expect(session.isConnected == false)
		#expect(connection.isConnected == false)
	}

	@Test("Typed QUIT from the selected server transcript reaches the wire")
	func quitFromSelectedServerTranscript() {
		let session = TestServerSession()
		session.recordedOutput.selectedItem = session
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()

		session.inputText("/quit E2E_QUIT", as: .privmsg, destination: session)

		#expect(session.sentLines as? [String] == ["QUIT :E2E_QUIT"])
		#expect(session.isQuitting)
		session.cancelPendingSessionTasks()
	}

	@Test("SERVER sends a typed request to the session's connection handler")
	func serverUsesInjectedConnectionHandler() {
		let session = TestServerSession()
		var requests: [ServerConnectionRequest] = []
		session.environment.services.connectToServer = { requests.append($0) }
		session.sendCommand("SERVER -TLS irc.example.test:6697 secret", completeTarget: false, target: nil)
		#expect(requests == [ServerConnectionRequest(
			serverAddress: "irc.example.test", serverPort: 6697, serverPassword: "secret",
			connectSecurely: true, channels: [],
			options: ServerConnectionOptions(
				connectWhenCreated: true, mergeConnectionIfPossible: false, selectFirstChannelAdded: false
			)
		)])
		#expect(session.sentLines.count == 0)
	}

	@Test("SERVER rejects malformed endpoints before invoking its connection handler")
	func serverRejectsInvalidEndpoint() {
		let session = TestServerSession()
		session.environment.services.connectToServer = { _ in Issue.record("Invalid endpoint reached connection handler") }
		session.sendCommand("SERVER irc.example.test:99999", completeTarget: false, target: nil)
	}

	private func parsed(_ input: String) throws -> ParsedUserCommand {
		try #require(ParsedUserCommand(input))
	}

	@Test
	func resolvesTheCommandIndexEntryForATypedCommand() throws {
		let command = try parsed("/JOIN #channel key")

		#expect(command.command == "JOIN")
		#expect(command.localCommand == .join)
		#expect(command.isDeveloperModeOnly == false)
		#expect(command.arguments.rest == "#channel key")
	}

	@Test
	func acceptsACommandWithoutTheLeadingSlash() throws {
		#expect(try parsed("join #channel").localCommand == .join)
	}

	@Test
	func resolvesTheShorthandCommandsToTheirOwnCases() throws {
		#expect(try parsed("/m +o alice").localCommand == .modeShortcut)
		#expect(try parsed("/t new topic").localCommand == .topicShortcut)
	}

	@Test
	func leavesAnUnknownCommandWithoutAnIndexEntry() throws {
		let command = try parsed("/nosuchcommand argument")

		#expect(command.localCommand == nil)
		#expect(command.command == "nosuchcommand")
		#expect(command.arguments.rest == "argument")
	}

	@Test(arguments: ["", " ", "\t", "/", "/ \t"])
	func rejectsAnEmptyCommand(input: String) {
		#expect(ParsedUserCommand(input) == nil)
	}

	/// The index marks a handful of commands developer-only. The flag has to
	/// survive parsing, because dispatch is what refuses them.
	@Test(arguments: ["recv", "join_random", "tage"])
	func reportsDeveloperOnlyCommands(name: String) throws {
		#expect(try parsed("/\(name)").isDeveloperModeOnly)
	}

	@Test(arguments: ["join", "msg", "topic", "quit"])
	func doesNotReportOrdinaryCommandsAsDeveloperOnly(name: String) throws {
		#expect(try parsed("/\(name)").isDeveloperModeOnly == false)
	}
}

@MainActor
struct CommandArgumentsTests {
	@Test("Argument text and formatting remain a snapshot after the editor changes", arguments: [false, true])
	func snapshotsMutableInput(consumesTarget: Bool) throws {
		let key = NSAttributedString.Key("CommandArgumentsTest")
		let source = NSMutableAttributedString(string: "target hello", attributes: [key: true])
		var arguments = CommandArguments(source)
		if consumesTarget {
			#expect(arguments.next() == "target")
		}
		source.setAttributedString(NSAttributedString(string: "changed"))
		let expected = consumesTarget ? "hello" : "target hello"
		#expect(arguments.rest == expected)
		let remainder = arguments.attributedRest
		#expect(remainder.string == expected)
		try #require(remainder.length > 0)
		#expect(remainder.attribute(key, at: 0, effectiveRange: nil) as? Bool == true)
	}

	@Test
	func walksTokensLeftToRightWithoutDestroyingTheLine() {
		var arguments = CommandArguments("#channel alice bye now")

		#expect(arguments.next() == "#channel")
		#expect(arguments.next() == "alice")
		#expect(arguments.rest == "bye now")
	}

	@Test
	func keepsReturningTheEmptyStringOnceExhausted() {
		var arguments = CommandArguments("only")

		#expect(arguments.next() == "only")
		#expect(arguments.next() == "")
		#expect(arguments.isEmpty)
	}

	@Test
	func countsTheTokensThatAreLeft() {
		var arguments = CommandArguments("a b c")

		#expect(arguments.tokenCount == 3)
		_ = arguments.next()
		#expect(arguments.tokenCount == 2)
	}

	@Test
	func handsBackTheUnconsumedRemainderWithItsAttributes() {
		let key = NSAttributedString.Key("CommandArgumentsTest")
		let source = NSMutableAttributedString(string: "target hello")
		source.addAttribute(key, value: true, range: NSRange(location: 7, length: 5))

		var arguments = CommandArguments(source)
		#expect(arguments.next() == "target")

		let remainder = arguments.attributedRest
		#expect(remainder.string == "hello")
		#expect(remainder.attribute(key, at: 0, effectiveRange: nil) as? Bool == true)
	}

	@Test
	func returnsAnEmptyRemainderOnceTheLineIsConsumed() {
		var arguments = CommandArguments("only")
		_ = arguments.next()

		#expect(arguments.attributedRest.length == 0)
	}

	@Test("A command line is long enough once it holds the fewest arguments its command takes", arguments: [
		("/ctcp bob version", true), ("/ctcp bob", false), ("/ctcp", false), ("/away", true),
	])
	func minimumArguments(line: String, isSatisfied: Bool) throws {
		#expect(try #require(ParsedUserCommand(line)).arguments.satisfiesMinimum == isSatisfied)
	}
}

@MainActor
@Suite("Commands with a channel or a target")
struct TargetedCommandTests {
	private func session() throws -> TestServerSession {
		let session = TestServerSession()
		session.markAsLoggedIn()
		_ = try #require(session.findConversationOrCreate("#room"))
		_ = try #require(session.findConversationOrCreate("alice", isDirect: true))
		return session
	}

	private func printed(by session: TestServerSession) -> [String] {
		session.printedLines.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
	}

	@Test("CTCP goes to the nickname on the line, whatever conversation it is typed in", arguments: ["alice", "#room", nil])
	func ctcpTarget(conversation: String?) throws {
		let session = try session()
		session.recordedOutput.selectedItem = session.findConversation("#room")

		session.sendCommand("ctcp bob version please", completeTarget: conversation != nil, target: conversation)

		#expect(session.sentLines as? [String] == ["PRIVMSG bob :\u{1}VERSION please\u{1}"])
	}

	@Test("TOPIC outside a channel says where it can be used")
	func topicNeedsAChannel() throws {
		let session = try session()
		session.sendCommand("topic hello", target: "alice")

		#expect(session.sentLines.count == 0)
		#expect(printed(by: session) == [String(localized: .IRC.thisCommandCanOnlyBeUsed)])
	}

	@Test("INVITE names an invalid nickname once and still invites the others")
	func inviteReportsInvalidNicknames() throws {
		let session = try session()
		session.sendCommand("invite bob #bad! 1!2 carol #room", target: "#room")

		#expect(session.sentLines as? [String] == ["INVITE bob #room", "INVITE carol #room"])
		#expect(printed(by: session) == [String(localized: .IRC.oneOrMoreArgumentsAreNot)])
	}
}
