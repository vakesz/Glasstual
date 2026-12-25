// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a server writes reaches the application as whole lines, in order, or
/// the connection fails and says so.
@Suite("Connection host inbound framing", .serialized)
nonisolated struct ConnectionHostInboundFramingTests {
	@Test("Real host framing preserves fragments, burst order, CRLF splits and final ERROR with EOF")
	@concurrent
	func inboundFramingPreservesWireOrder() async throws {
		let burst = (0 ..< 12000).map { "NOTICE me :line \($0)" }
		let (outcome, log) = try await Self.receiveFromPeer([
			Data("PING :frag".utf8), Data("mented\r".utf8), Data("\n".utf8),
			Data((burst.joined(separator: "\n") + "\nERROR :final rejection\r\n").utf8),
		])

		#expect(log.first?.isConnect == true, "the first server bytes preceded readiness")
		#expect(outcome.text == ["PING :fragmented"] + burst + ["ERROR :final rejection"])

		let terminal = Array(log.suffix(3))
		try #require(terminal.count == 3)
		guard case .didReceive = terminal[0], case .didCloseReadStream = terminal[1], case .didDisconnect(nil) = terminal[2] else {
			Issue.record("Final line, EOF and successful disconnect did not arrive in order")
			return
		}
	}

	/** Every CR at the end of a line belongs to the terminator.

	 A server whose MOTD file has CRLF line endings writes each of those lines
	 as `CR CR LF`. Both framing paths are covered: the line that arrives whole
	 inside one read, and the line that had to wait in the buffer for its
	 terminator. */
	@Test("A doubled terminator leaves no carriage return on the line")
	@concurrent
	func doubledCarriageReturnsAreTerminators() async throws {
		let (outcome, _) = try await Self.receiveFromPeer([
			Data(":server 372 me :- whole\r\r\n".utf8),
			Data(":server 372 me :- frag".utf8),
			Data("mented\r\r".utf8),
			Data("\nERROR :finished\r\n".utf8),
		])

		#expect(outcome.text == [":server 372 me :- whole", ":server 372 me :- fragmented", "ERROR :finished"])
	}

	@Test("Host rejects an oversized line whether or not its last chunk includes a newline", arguments: [true, false])
	@concurrent
	func oversizedLineFailsExplicitly(_ terminated: Bool) async throws {
		var chunks = Array(repeating: Data(repeating: 0x78, count: 4096), count: 4)
		chunks.append(Data((terminated ? "x\n" : "x").utf8))
		let (outcome, _) = try await Self.receiveFromPeer(chunks)

		#expect(outcome.error != nil)
		#expect(outcome.lines.isEmpty)
	}

	@Test("A line exactly at the host byte ceiling is delivered without truncation")
	@concurrent
	func exactLineCeilingIsAccepted() async throws {
		var chunks = Array(repeating: Data(repeating: 0x78, count: 4096), count: 4)
		chunks.append(Data("\nERROR :finished\n".utf8))
		let (outcome, _) = try await Self.receiveFromPeer(chunks)

		#expect(outcome.lines == [Data(repeating: 0x78, count: 16 * 1024), Data("ERROR :finished".utf8)])
		#expect(outcome.error == nil)
	}

	/** The longest line a conforming server sends: 8191 bytes of IRCv3 tags,
	 counting the `@` and the space after them, then a body as long as the
	 largest `LINELEN` the application believes. */
	@Test("A maximal tagged line is delivered intact")
	@concurrent
	func aMaximalTaggedLineIsDelivered() async throws {
		let tagPrefix = "@label="
		let tags = tagPrefix + String(repeating: "t", count: 8191 - tagPrefix.utf8.count - 1) + " "
		let bodyPrefix = ":server NOTICE me :"
		let body = bodyPrefix + String(repeating: "b", count: 2040 - bodyPrefix.utf8.count)
		let line = Data((tags + body).utf8)
		#expect(line.count == 8191 + 2040)

		let (outcome, _) = try await Self.receiveFromPeer([
			line.prefix(5000), line.dropFirst(5000) + Data("\r\nERROR :finished\r\n".utf8),
		])

		#expect(outcome.lines == [line, Data("ERROR :finished".utf8)])
		#expect(outcome.error == nil)
	}

	@Test("EOF with an unterminated line reports a protocol error instead of silent loss")
	@concurrent
	func truncatedLineFailsExplicitly() async throws {
		let (outcome, _) = try await Self.receiveFromPeer([Data("PING :valid\r\nERROR :truncated".utf8)])

		#expect(outcome.text == ["PING :valid"])
		#expect(outcome.error != nil)
	}

	/// Sends `chunks` to the host and returns what it reported up to the disconnect.
	private static func receiveFromPeer(
		_ chunks: [Data]
	) async throws -> (outcome: ConnectionHostHarness.Disconnection, log: [ConnectionHostEvent]) {
		let server = LoopbackTCPServer()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		let sending = Task { try await server.sendToClient(chunks) }
		defer { sending.cancel() }

		return try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await (harness.untilDisconnected(), harness.log)
		}
	}
}
