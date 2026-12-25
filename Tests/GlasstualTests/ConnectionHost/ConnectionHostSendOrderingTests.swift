// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** What the application hands the connection host has to reach the wire, all of
 it and in the order it was handed over.

 The host answers NSXPC on a serial queue but does its work on an actor, and
 only one write is in flight at a time. Neither seam may drop or reorder a
 line. */
@Suite("Connection host send ordering", .serialized)
nonisolated struct ConnectionHostSendOrderingTests {
	@Test("Lines handed over one after another reach the wire in that order")
	@concurrent
	func sequentialSendsKeepWireOrder() async throws {
		let sent = Self.testLines
		let received = try await Self.driveConnection { harness, _ in
			for line in sent {
				harness.send(line)
			}
		}

		#expect(received == sent, "the lines did not arrive, or did not arrive in order")
	}

	@Test("Lines handed over from many tasks at once all reach the wire")
	@concurrent
	func concurrentSendsAreNeverDropped() async throws {
		let sent = Self.testLines
		let received = try await Self.driveConnection { harness, _ in
			let host = harness.host
			await withTaskGroup(of: Void.self) { group in
				for line in sent {
					group.addTask {
						host.send(Data((line + "\r\n").utf8))
					}
				}
			}
		}

		#expect(received.count == sent.count, "a line was dropped or sent twice")
		#expect(Set(received) == Set(sent), "the lines that arrived are not the lines that were sent")
	}

	@Test("Registration traffic cannot consume the post-registration flood allowance")
	@concurrent
	func registrationHasSeparateFloodBudget() async throws {
		let received = try await Self.driveConnection(sentinel: .bypassingFloodControl) { harness, server in
			harness.send("CAP LS 302")
			harness.send("NICK tester")
			let registration = try await server.lines(waitingFor: 2)
			try #require(registration.count == 2)
			harness.host.enforceFloodControl()
			harness.send("PRIVMSG NickServ :IDENTIFY test-only")
			// A bypassing sentinel could overtake the line still being queued, so wait for it.
			_ = try await server.lines(waitingFor: 3)
		}
		#expect(received == ["CAP LS 302", "NICK tester", "PRIVMSG NickServ :IDENTIFY test-only"])
	}

	@Test("Connect commands precede automatic JOIN on the real XPC wire")
	@MainActor
	func connectCommandsPrecedeJoinOnWire() async throws {
		let server = LoopbackTCPServer()
		let port = try await server.start()
		let session = TestServerSession(configDictionary: [
			"nickname": "tester",
			"loginCommands": ["raw MODE tester +i", "msg NickServ IDENTIFY test-only", "raw WHOIS tester"],
		])
		session.forwardsSentLines = true
		session.forwardsProcessedMessages = true
		_ = try #require(session.findConversationOrCreate("#order"))
		var config = ConnectionConfig()
		config.serverAddress = "127.0.0.1"
		config.serverPort = port
		config.diagnostics = ConnectionDiagnostics()
		let connection = Connection(config: config, onSession: session)
		session.socket = connection
		defer {
			connection.close()
			session.stopAllTimers()
			session.cancelPendingSessionTasks()
			Task { await server.stop() }
		}
		connection.open()
		let registration = try await server.lines(waitingFor: 3)
		try #require(registration.count == 3)
		try await server.sendToClient([Data(":irc.example.org CAP * LS :\r\n".utf8)], finishing: false)
		let capabilities = try await server.lines(waitingFor: 4)
		try #require(capabilities.last == "CAP END")
		try await server.sendToClient([Data(":irc.example.org 001 tester :Welcome\r\n".utf8)], finishing: false)
		let commands = try await server.lines(waitingFor: 7)
		#expect(Array(commands.suffix(3)) == ["MODE tester +i", "PRIVMSG NickServ :IDENTIFY test-only", "WHOIS tester"])
		#expect(!commands.contains { $0.hasPrefix("JOIN ") })
		#expect(session.startup.authentication == .waiting(identificationSent: true))
		try await server.sendToClient([
			Data(":NickServ!NickServ@services. NOTICE tester :You are now identified\r\n".utf8),
		], finishing: false)
		let joined = try await server.lines(waitingFor: 8)
		#expect(joined.last == "JOIN #order")
		#expect(session.startup.authenticationTimer == nil)
	}

	@Test("Queued PONGs bypass an exhausted flood window and retain their own order")
	@concurrent
	func queuedPongsBypassFloodControl() async throws {
		let primingLine = "PRIVMSG #order :consume flood allowance"
		let received = try await Self.driveConnection(sentinel: .bypassingFloodControl) { harness, server in
			harness.host.enforceFloodControl()
			harness.send(primingLine)
			// Confirm the valid one-message allowance is exhausted before testing bypass writes.
			let primingLines = try await server.lines(waitingFor: 1)
			try #require(primingLines == [primingLine])
			for line in Self.testLines {
				harness.send(line)
			}
			harness.send("PONG :one", bypassQueue: true)
			harness.send("PONG :two", bypassQueue: true)
		}
		#expect(received == [primingLine, "PONG :one", "PONG :two"])
	}

	// MARK: - The harness

	private static var testLines: [String] {
		(0 ..< 64).map { "PRIVMSG #order :line \($0)" }
	}

	/** The line sent after everything `send` hands over, so the listener can tell
	 when the last of it has arrived. It queues like any other line, which is
	 right while nothing holds ordinary lines back; once flood control has
	 spent its allowance an ordinary line would wait behind the rest, so the
	 test says to send it past the queue. */
	private enum Sentinel {
		case ordinary
		case bypassingFloodControl
	}

	private static let sentinelLine = "PONG :sentinel"

	/** Connects the real service to a loopback listener, runs `send` once the
	 host reports the connection up, and returns the lines the listener read
	 before the sentinel that follows them. */
	private static func driveConnection(
		sentinel: Sentinel = .ordinary,
		_ send: (ConnectionHostHarness, LoopbackTCPServer) async throws -> Void
	) async throws -> [String] {
		let server = LoopbackTCPServer()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		var config = ConnectionHostHarness.config(port: port)
		// Keep refills outside the fixture's bounded connection and receive waits.
		config.setFloodControl(delayInterval: 60, maximumMessages: 1)

		return try await ConnectionHostHarness.run(config) { harness in
			try await harness.untilConnected()
			try await send(harness, server)
			harness.send(sentinelLine, bypassQueue: sentinel == .bypassingFloodControl)
			return try await server.lines(through: sentinelLine)
		}
	}
}
