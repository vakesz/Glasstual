// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Network
import Testing

/** One host, one connection, and no longer than the application that asked for
 it. The service process is shared, so a socket nobody owns would stay open for
 as long as any other connection does. */
@Suite("Connection host lifetime", .serialized)
nonisolated struct ConnectionHostLifetimeTests {
	@Test("A second open on one host is refused, and the refusal is reported")
	@concurrent
	func secondOpenIsRefused() async throws {
		let first = LoopbackTCPServer()
		let port = try await first.start()
		defer { Task { await first.stop() } }

		let error = try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await harness.untilConnected()
			harness.host.open(with: ConnectionConfigEnvelope(config: ConnectionHostHarness.config(port: port)))
			return try await harness.untilDisconnected().error
		}

		#expect(error?.domain == connectionErrorDomain)
		#expect(error?.code == Int(ConnectionErrorCode.other.rawValue))
	}

	@Test("A client that goes away takes its connection with it")
	@concurrent
	func losingTheClientClosesTheSocket() async throws {
		let server = LoopbackTCPServer()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await harness.untilConnected()
			harness.invalidateService()
			try await server.waitForPeerClose()
		}
	}

	/** The open is on its way when the client goes away, so the host may or may
	 not have dialled. Either way nothing may be left connected: every dial the
	 listener saw has to end. */
	@Test("A client that goes away while the host is opening leaves no connection")
	@concurrent
	func losingTheClientWhileOpeningLeavesNothing() async throws {
		let server = DialCountingListener()
		let port = try await server.start()
		defer { Task { await server.stop() } }

		for _ in 0 ..< 10 {
			try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
				harness.invalidateService()
			}
		}

		try await ConnectionHostHarness.run(ConnectionHostHarness.config(port: port)) { harness in
			try await harness.untilConnected()
			harness.host.close()
			_ = try await harness.untilDisconnected()
		}
		try await server.waitUntilEveryDialEnded()
	}
}

/// Accepts every dial and keeps count of the ones still open.
private actor DialCountingListener {
	private var listener: LoopbackListener?
	private var open: [ObjectIdentifier: NWConnection] = [:]
	private var accepted = 0
	private let changes = ArrivalGate()

	func start() async throws -> UInt16 {
		let listener = try await LoopbackListener.start(using: .tcp) { [weak self] connection in
			Task { await self?.accept(connection) }
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		open.values.forEach { $0.cancel() }
		open.removeAll()
		listener?.stop()
	}

	func waitUntilEveryDialEnded() async throws {
		try await changes.wait(for: "every dial to end") { accepted > 0 && open.isEmpty ? () : nil }
	}

	private func accept(_ connection: NWConnection) {
		accepted += 1
		open[ObjectIdentifier(connection)] = connection
		connection.start(queue: .global())
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, _, _ in
			/* Nothing here ever sends, so whatever ends the read is the close. */
			Task { await self?.ended(connection) }
		}
	}

	private func ended(_ connection: NWConnection) {
		connection.cancel()
		open.removeValue(forKey: ObjectIdentifier(connection))
		changes.signal()
	}
}
