// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

extension ConnectionConfig {
	nonisolated static func webSocket( // nonisolated: pure
		port: UInt16,
		secure: Bool = false,
		address: String = "127.0.0.1",
		path: String = "/",
		offering subprotocols: [WebSocketSubprotocol] = [.text, .binary]
	) -> ConnectionConfig {
		var config = ConnectionHostHarness.config(port: port, secure: secure, address: address)
		config.transport = .webSocket(WebSocketTransportOptions(path: path, subprotocols: subprotocols))
		return config
	}
}

extension LoopbackWebSocketFraming.ClientFrame {
	nonisolated var isClose: Bool { // nonisolated: pure
		opcode == 0x8
	}

	/// The code a close frame carries, or `nil` when it carries none.
	nonisolated var closeCode: UInt16? { // nonisolated: pure
		guard isClose, payload.count >= 2 else { return nil }

		return UInt16(payload[payload.startIndex]) << 8 | UInt16(payload[payload.startIndex + 1])
	}
}

/** WebSocket connections through the real XPC service against a loopback
 server that speaks RFC 6455 from its own framing, so what the host put on the
 wire is checked byte for byte. */
@Suite("WebSocket transport over loopback", .serialized)
nonisolated struct WebSocketLoopbackTests {
	@Test("text.ircv3.net: a minimal upgrade, one masked text message per line, and lines without terminators")
	@concurrent
	func textSubprotocol() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port, path: "/irc?x=1")) { harness in
			#expect(try await harness.untilNegotiated() == "text.ircv3.net")

			let opening = harness.log.compactMap { event -> String? in
				switch event {
				case .didConnect: "connect"
				case .didNegotiate: "negotiate"
				case .didReceive: "receive"
				default: nil
				}
			}
			#expect(opening == ["connect", "negotiate"])

			let head = try await server.upgradeRequest()
			#expect(head.hasPrefix("GET /irc?x=1 HTTP/1.1\r\n"))
			#expect(LoopbackWebSocketFraming.header("Host", in: head) == "127.0.0.1:\(port)")
			#expect(LoopbackWebSocketFraming.offeredSubprotocols(in: head) == ["text.ircv3.net", "binary.ircv3.net"])
			#expect(LoopbackWebSocketFraming.header("Sec-WebSocket-Extensions", in: head) == nil)
			#expect(LoopbackWebSocketFraming.header("Origin", in: head) == nil)
			#expect(LoopbackWebSocketFraming.header("Cookie", in: head) == nil)

			harness.send("NICK tester")
			harness.send("USER tester 0 * :Tester")

			let frames = try await server.frames(count: 2)
			#expect(frames.map(\.opcode) == [0x1, 0x1])
			#expect(frames.allSatisfy { $0.isMasked && $0.isFinal })
			#expect(ConnectionHostHarness.strings(frames.map(\.payload)) == ["NICK tester", "USER tester 0 * :Tester"])

			try await server.send(
				LoopbackWebSocketFraming.text(":s 001 tester :one") + LoopbackWebSocketFraming.text(":s 002 tester :two\r\n")
			)

			let received = try await harness.lines(count: 2)
			#expect(ConnectionHostHarness.strings(received.lines) == [":s 001 tester :one", ":s 002 tester :two"])
		}
	}

	@Test("binary.ircv3.net: bytes in either direction are passed through untouched")
	@concurrent
	func binarySubprotocol() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port, offering: [.binary, .text])) { harness in
			#expect(try await harness.untilNegotiated() == "binary.ircv3.net")

			let latin1 = Data("PRIVMSG #a :caf".utf8) + Data([0xE9])
			harness.host.send(latin1 + Data([0x0D, 0x0A]))

			let frame = try #require(try await server.frames(count: 1).first)
			#expect(frame.opcode == 0x2)
			#expect(frame.payload == latin1)

			try await server.send(LoopbackWebSocketFraming.serverFrame(0x2, Data(":s NOTICE a :".utf8) + Data([0xE9, 0xFF])))

			let received = try await harness.lines(count: 1)
			#expect(received.lines == [Data(":s NOTICE a :".utf8) + Data([0xE9, 0xFF])])
		}
	}

	@Test("No subprotocol: the callback reports none, messages are split into lines, and lines go out as text without CRLF")
	@concurrent
	func noSubprotocol() async throws {
		let server = try LoopbackWebSocketServer(secure: false, choosingSubprotocol: { _ in nil })
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			#expect(try await harness.untilNegotiated() == nil)

			harness.send("NICK tester")

			let frame = try #require(try await server.frames(count: 1).first)
			#expect(frame.opcode == 0x1)
			#expect(ConnectionHostHarness.strings([frame.payload]) == ["NICK tester"])

			try await server.send(LoopbackWebSocketFraming.text(":s 001 tester :one\r\n:s 002 tester :two\r\n"))

			let received = try await harness.lines(count: 2)
			#expect(ConnectionHostHarness.strings(received.lines) == [":s 001 tester :one", ":s 002 tester :two"])
		}
	}

	@Test("A server ping is answered with a pong carrying its payload")
	@concurrent
	func pingIsAnswered() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			_ = try await harness.untilNegotiated()
			try await server.send(LoopbackWebSocketFraming.serverFrame(0x9, Data("token".utf8)))

			let pong = try await server.frame { $0.opcode == 0xA }
			#expect(pong.payload == Data("token".utf8))
			#expect(pong.isMasked)
		}
	}

	/** RFC 6455 §5.5.3 lets a client answer only the most recent ping.
	 Answering the last of each read is enough; a thousand pings in a few reads
	 get a few pongs. */
	@Test("A read packed with pings is answered with one pong, for the last of them")
	@concurrent
	func pingFloodIsAnsweredOnce() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			_ = try await harness.untilNegotiated()
			var flood = Data()
			for index in 0 ..< 1000 {
				flood.append(LoopbackWebSocketFraming.serverFrame(0x9, Data("p\(index)".utf8)))
			}
			flood.append(LoopbackWebSocketFraming.text(":s 001 tester :after"))
			try await server.send(flood)

			_ = try await harness.lines(count: 1)
			_ = try await server.frame { $0.opcode == 0xA && $0.payload == Data("p999".utf8) }

			let pongs = await server.frames.filter { $0.opcode == 0xA }
			#expect(pongs.count < 10, "\(pongs.count) pongs answered 1000 pings")
		}
	}

	@Test("A 5,000-line burst arrives in order and in far fewer batches than lines")
	@concurrent
	func burstIsBatched() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port)) { harness in
			_ = try await harness.untilNegotiated()

			let expected = (0 ..< 5000).map { ":s PRIVMSG #a :burst \($0)" }
			var burst = Data()
			for line in expected {
				burst.append(LoopbackWebSocketFraming.text(line))
			}
			try await server.send(burst)

			let received = try await harness.lines(count: expected.count)
			#expect(ConnectionHostHarness.strings(received.lines) == expected)
			#expect(received.batches < expected.count / 10, "\(received.batches) batches for \(expected.count) lines")
		}
	}
}
