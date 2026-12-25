// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// A write or a read that cannot make progress never holds back the commands
/// that end the connection, and never queues without bound.
@Suite("Connection host backpressure", .serialized)
nonisolated struct ConnectionHostBackpressureTests {
	/// More than the TCP window can hold while the peer never reads.
	private static let unwritablePayload = Data(repeating: 0x78, count: 32 * 1024 * 1024)

	@Test("Close and certificate export pass queued writes during a stalled TLS handshake")
	@concurrent
	func stalledHandshakeDoesNotBlockControl() async throws {
		let server = LoopbackTCPServer()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port, secure: true)) { harness in
			harness.send("CAP LS 302")
			harness.send("NICK tester")
			_ = try await harness.exportedTrust()
			harness.host.close()

			_ = try await harness.untilDisconnected()
			#expect(harness.log.contains(where: \.isConnect) == false, "a stalled TLS handshake was reported connected")
		}
	}

	@Test("An established connection with a backpressured writer still exports and closes")
	@concurrent
	func backpressuredWriterDoesNotBlockControl() async throws {
		let server = LoopbackTCPServer(readsTraffic: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await harness.untilConnected()
			harness.host.send(Self.unwritablePayload)
			harness.send("NICK tester")
			_ = try await harness.exportedTrust()
			harness.host.close()

			_ = try await harness.untilDisconnected()
		}
	}

	/** A close the application asks for is a clean disconnect, even when a
	 write is stuck in the transport: the write's own cancellation is not the
	 reason for the disconnect. */
	@Test("Closing while a write is blocked reports a disconnect without an error")
	@concurrent
	func closeDuringBlockedWriteIsClean() async throws {
		let server = LoopbackTCPServer(readsTraffic: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await harness.untilConnected()
			harness.host.send(Self.unwritablePayload)
			// A round trip through the host, so the write is under way first.
			_ = try await harness.exportedTrust()
			harness.host.close()

			let outcome = try await harness.untilDisconnected()
			#expect(outcome.error == nil)
		}
	}

	/** The host reads the next chunk only once the application has answered
	 for the last one.

	 The reply is the flow control: a read that arrives while the previous one is
	 unanswered would let a server that sends faster than the main actor can keep
	 up fill a queue between the processes. The first answer is held until the
	 server has written everything, which is when an unthrottled host would
	 already have delivered more. */
	@Test("The host delivers no further read until the application acknowledges the last")
	@concurrent
	func readsWaitForTheApplicationsAcknowledgement() async throws {
		let burst = (0 ..< 4000).map { "NOTICE me :line \($0)" }
		let chunks = stride(from: 0, to: burst.count, by: 500).map { start in
			Data(burst[start ..< min(start + 500, burst.count)].map { $0 + "\r\n" }.joined().utf8)
		}
		let server = LoopbackTCPServer()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		let sending = Task { try await server.sendToClient(chunks) }
		defer { sending.cancel() }

		var lines: [Data] = []
		var reads = 0
		var overlaps = 0
		try await ConnectionHostHarness.run(
			ConnectionHostHarness.config(port: port),
			withholdingAcknowledgements: true
		) { harness in
			while let event = await harness.next(), event.isDisconnect == false {
				switch event {
				case let .didReceive(batch):
					lines.append(contentsOf: batch)
				case let .withheldRead(overlapped, acknowledge):
					reads += 1
					overlaps += overlapped ? 1 : 0
					if reads == 1 {
						try await sending.value
					}
					acknowledge()
				default:
					break
				}
			}
		}

		#expect(overlaps == 0, "a read was delivered before the previous one was acknowledged")
		#expect(reads >= 2)
		#expect(ConnectionHostHarness.strings(lines) == burst)
	}
}
