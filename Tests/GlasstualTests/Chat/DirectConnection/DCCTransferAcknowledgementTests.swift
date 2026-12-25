// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Network
import Testing

/// What a sender makes of the byte counts a receiver reports back, and of their absence.
@Suite("DCC transfer acknowledgements")
struct DCCTransferAcknowledgementTests {
	@Test("A peer that never acknowledges and closes completes, but not as acknowledged", .timeLimit(.minutes(1)))
	func acklessCompletion() async throws {
		let events = try await send(100_003) { peer in
			try await Self.read(100_003, from: peer)
			try await peer.send(Data(), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.completion) == .unacknowledged)
	}

	@Test("A truncated acknowledgement followed by the end of the stream is a failure", .timeLimit(.minutes(1)))
	func truncatedAcknowledgementFails() async throws {
		let events = try await send(1) { peer in
			try await Self.read(1, from: peer)
			try await peer.send(Data([0, 0]), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .closedByPeer)
	}

	@Test("A peer that acknowledges half the file and closes did not get it", .timeLimit(.minutes(1)))
	func halfAcknowledged() async throws {
		let events = try await send(100_002) { peer in
			try await Self.read(100_002, from: peer)
			try await peer.send(DCCTransfer.acknowledgement(for: 50001), endOfStream: true)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .closedByPeer)
	}

	@Test("A nonsense acknowledgement does not stop the send", .timeLimit(.minutes(1)))
	func nonsenseAcknowledgement() async throws {
		let size = 4 * 1024 * 1024
		let events = try await send(size) { peer in
			try await peer.send(DCCTransfer.acknowledgement(for: UInt64(size) + 1))
			try await Self.read(size, from: peer)
			try await peer.send(DCCTransfer.acknowledgement(for: UInt64(size)))
		}
		#expect(events.last.flatMap(TransferFixture.completion) == .acknowledged)
	}

	@Test("Acknowledgements that keep advancing outlast the wait for the last one", .timeLimit(.minutes(1)))
	func slowAcknowledgements() async throws {
		let events = try await send(8, closeTimeout: .seconds(1)) { peer in
			try await Self.read(8, from: peer)
			for received in UInt64(1) ... 8 {
				try await Task.sleep(for: .milliseconds(200))
				try await peer.send(DCCTransfer.acknowledgement(for: received))
			}
		}
		#expect(events.last.map(TransferFixture.isFinished) == true)
	}

	@Test("A peer that goes silent once it has been sent everything stalls the transfer", .timeLimit(.minutes(1)))
	func silentPeer() async throws {
		let events = try await send(8, closeTimeout: .milliseconds(100)) { peer in
			try await Self.read(8, from: peer)
			// Holds the connection open until the sender gives up.
			_ = try? await peer.receive(atLeast: 1, atMost: 1)
		}
		#expect(events.last.flatMap(TransferFixture.failure) == .stalled)
	}

	@Test(
		"The acknowledgement is the running total as a big-endian 32-bit count",
		arguments: [
			(UInt64(0), Data([0, 0, 0, 0])),
			(UInt64(1), Data([0, 0, 0, 1])),
			(UInt64(65536), Data([0, 1, 0, 0])),
			(UInt64(UInt32.max), Data([255, 255, 255, 255])),
			// Past 4 GiB the count wraps, as the protocol says.
			(UInt64(UInt32.max) + 2, Data([0, 0, 0, 1])),
		]
	)
	func acknowledgementCarriesTheRunningTotal(byteCount: UInt64, expected: Data) {
		#expect(DCCTransfer.acknowledgement(for: byteCount) == expected)
	}

	/// Offers `byteCount` bytes and lets `peer` answer over a plain connection,
	/// which stays open until `peer` returns.
	private func send(
		_ byteCount: Int,
		closeTimeout: Duration = .seconds(30),
		to peer: @escaping @Sendable (NetworkConnection<TCP>) async throws -> Void
	) async throws -> [DCCTransferEvent] {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let source = directory.appendingPathComponent("source")
		try Data(repeating: 7, count: byteCount).write(to: source)
		var config = try TransferFixture.listeningSender(
			file: TransferFixture.source(source), fileSize: UInt64(byteCount)
		)
		config.closeTimeout = closeTimeout
		let sender = DCCTransfer(config: config)
		var answering: Task<Void, Error>?
		var events: [DCCTransferEvent] = []
		await sender.start()
		for await event in sender.events {
			events.append(event)
			if case let .listening(port) = event {
				let endpoint = try NWEndpoint.hostPort(
					host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port))
				)
				answering = Task {
					try await peer(NetworkConnection(to: endpoint, using: .parameters { TCP() }))
				}
			}
		}
		try await answering?.value
		return events
	}

	private nonisolated static func read(_ byteCount: Int, from connection: NetworkConnection<TCP>) async throws { // nonisolated: pure
		var count = 0
		while count < byteCount {
			count += try await connection.receive(atLeast: 1, atMost: 65536).content.count
		}
	}
}
