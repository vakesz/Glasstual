// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// How a WebSocket connection ends: which lines still arrive, what the
/// application is told, and which close code the server reads.
@Suite("WebSocket closing over loopback", .serialized)
nonisolated struct WebSocketClosingLoopbackTests {
	@Test("A normal close delivers every line sent before it, then disconnects cleanly and is answered")
	@concurrent
	func normalCloseDeliversEarlierLines() async throws {
		var burst = Data()
		for index in 0 ..< 200 {
			burst.append(LoopbackWebSocketFraming.text(":s NOTICE * :line \(index)"))
		}
		burst.append(LoopbackWebSocketFraming.text("ERROR :Closing link"))
		burst.append(LoopbackWebSocketFraming.close(code: 1000))

		let (outcome, closeCode) = try await Self.disconnection(afterSending: burst)
		#expect(outcome.text == (0 ..< 200).map { ":s NOTICE * :line \($0)" } + ["ERROR :Closing link"])
		#expect(outcome.closedReadStream)
		#expect(outcome.error == nil)
		#expect(closeCode == 1000)
	}

	@Test("An error close reports its code and a sanitized reason")
	@concurrent
	func errorCloseReportsCodeAndReason() async throws {
		let (outcome, closeCode) = try await Self.disconnection(afterSending:
			LoopbackWebSocketFraming.text("before") + LoopbackWebSocketFraming.close(code: 4000, reason: "bye\u{202E}\r\n!"))
		#expect(outcome.text == ["before"])
		#expect(outcome.closedReadStream == false)

		let error = try Self.protocolFailure(outcome)
		#expect(error.localizedDescription.contains("4000"))
		#expect(error.localizedDescription.contains("bye!"))
		#expect(error.localizedDescription.contains("\u{202E}") == false)
		#expect(error.localizedDescription.contains("\n") == false)
		#expect(closeCode == 4000)
	}

	@Test("A close carrying a code a peer may not send fails the connection with 1002", arguments: [1005, 1006, 1015, 2000] as [UInt16])
	@concurrent
	func invalidCloseCodeIsAProtocolViolation(code: UInt16) async throws {
		let (outcome, closeCode) = try await Self.disconnection(afterSending:
			LoopbackWebSocketFraming.text("before") + LoopbackWebSocketFraming.close(code: code))
		#expect(outcome.text == ["before"])
		_ = try Self.protocolFailure(outcome)
		#expect(closeCode == 1002)
	}

	@Test("A text message that is not UTF-8 fails the connection after the lines before it, with close code 1007")
	@concurrent
	func invalidTextFailsWithInvalidPayloadData() async throws {
		let (outcome, closeCode) = try await Self.disconnection(afterSending:
			LoopbackWebSocketFraming.text("before")
				+ LoopbackWebSocketFraming.serverFrame(0x1, Data("PRIVMSG #a :".utf8) + Data([0xC3, 0x28])))
		#expect(outcome.text == ["before"])
		_ = try Self.protocolFailure(outcome)
		#expect(closeCode == 1007)
	}

	@Test("A message over 16 KiB fails the connection after the lines before it, with close code 1009")
	@concurrent
	func oversizedMessageFailsTheConnection() async throws {
		let (outcome, closeCode) = try await Self.disconnection(afterSending:
			LoopbackWebSocketFraming.text("before")
				+ LoopbackWebSocketFraming.serverFrame(0x1, Data(repeating: 0x61, count: 16 * 1024 + 1)))
		#expect(outcome.text == ["before"])
		_ = try Self.protocolFailure(outcome)
		#expect(closeCode == 1009)
	}

	@Test("A negotiated message carrying two lines fails the connection after the lines before it, with close code 1002")
	@concurrent
	func smuggledLineFailsTheConnection() async throws {
		let (outcome, closeCode) = try await Self.disconnection(afterSending:
			LoopbackWebSocketFraming.text("one") + LoopbackWebSocketFraming.text("two")
				+ LoopbackWebSocketFraming.text("PING :x\nQUIT :smuggled"))
		#expect(outcome.text == ["one", "two"])
		_ = try Self.protocolFailure(outcome)
		#expect(closeCode == 1002)
	}

	@Test("A refused upgrade names the HTTP status and never reports a connection")
	@concurrent
	func refusedUpgrade() async throws {
		let server = try LoopbackWebSocketServer(secure: false, rejectingWith: 404)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			let error = try await Self.protocolFailure(harness.untilDisconnected())
			#expect(error.localizedDescription.contains("404"))
			#expect(harness.log.contains(where: \.isConnect) == false)
		}
	}

	@Test("Closing an open WebSocket sends a normal close within two seconds and disconnects cleanly")
	@concurrent
	func ownerCloseSendsNormalClosure() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			_ = try await harness.untilNegotiated()
			harness.host.close()

			let close = try await server.frame(timeout: .seconds(2), where: \.isClose)
			#expect(close.closeCode == 1000)
			#expect(close.isMasked)

			let outcome = try await harness.untilDisconnected()
			#expect(outcome.error == nil)
		}
	}

	// MARK: - The harness

	/// Upgrades, sends `frames` and returns how the connection ended, with the
	/// code of the close frame the server read.
	private static func disconnection(
		afterSending frames: Data
	) async throws -> (outcome: ConnectionHostHarness.Disconnection, closeCode: UInt16?) {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		return try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			_ = try await harness.untilNegotiated()
			try await server.send(frames)

			let outcome = try await harness.untilDisconnected()
			return try await (outcome, server.frame(where: \.isClose).closeCode)
		}
	}

	private static func protocolFailure(_ outcome: ConnectionHostHarness.Disconnection) throws -> NSError {
		let error = try #require(outcome.error)
		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.other.rawValue))
		return error
	}
}
