// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network
import Security

/** A loopback TLS listener that offers exactly the suites it is given, and
 counts how many times it was dialled.

 The count is what the retry is measured by: the application is told nothing
 about the first dial, by design, so the listener is the only place the two are
 distinguishable. A connection reaches `newConnectionHandler` before its
 handshake runs, so a handshake the listener refuses is counted too.

 Connections are taken in the order the listener delivers them: the handler only
 yields into a stream, and one task counts. That order is what lets
 ``dialsArrived()`` say that nothing was still on its way. */
actor LegacyCipherSuiteListener {
	private let parameters: NWParameters
	private var listener: LoopbackListener?
	private let barrierGate = ArrivalGate()
	private let arrivals: AsyncStream<NWConnection>
	private let arrivalContinuation: AsyncStream<NWConnection>.Continuation
	private var counting: Task<Void, Never>?
	private var peers: [NWConnection] = []
	/// The remote port of each connection, in the order they arrived.
	private var arrivedFromPorts: [UInt16] = []
	/// Whether a WebSocket upgrade request is answered, so that a `wss` dial
	/// gets as far as reporting itself secured.
	private let answersWebSocketUpgrade: Bool
	private var upgradeRequests: [ObjectIdentifier: Data] = [:]
	private var answeredUpgrades: Set<ObjectIdentifier> = []

	init(offering suites: [UInt16], answeringWebSocketUpgrade answersWebSocketUpgrade: Bool = false) throws {
		self.answersWebSocketUpgrade = answersWebSocketUpgrade

		let options = NWProtocolTLS.Options()

		try sec_protocol_options_set_local_identity(options.securityProtocolOptions, LoopbackNetwork.loopbackIdentity())
		/* TLS 1.3 has no static-RSA suite, so a server that is to offer one is a
		 TLS 1.2 server. */
		sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
		sec_protocol_options_set_max_tls_protocol_version(options.securityProtocolOptions, .TLSv12)

		for suite in suites {
			guard let value = tls_ciphersuite_t(rawValue: suite) else { continue }

			sec_protocol_options_append_tls_ciphersuite(options.securityProtocolOptions, value)
		}

		parameters = NWParameters(tls: options)
		(arrivals, arrivalContinuation) = AsyncStream<NWConnection>.makeStream()
	}

	func start() async throws -> UInt16 {
		counting = Task { [arrivals] in
			for await connection in arrivals {
				self.accept(connection)
			}
		}

		let listener = try await LoopbackListener.start(using: parameters) { [arrivalContinuation] connection in
			arrivalContinuation.yield(connection)
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		arrivalContinuation.finish()
		counting?.cancel()
		peers.forEach(LoopbackNetwork.close)
		peers.removeAll()
		listener?.stop()
	}

	func sendOverlongLine() async throws {
		guard let peer = peers.last else { throw LoopbackServerError.peerNeverArrived }
		try await LoopbackNetwork.send(Data(repeating: 0x61, count: 16 * 1024 + 1), on: peer)
	}

	/** How many connections reached the listener before one the test makes itself.

	 The barrier is made after the host has reported its last event, and the
	 listener takes connections in arrival order, so once the barrier has been
	 counted everything the host dialled before it has been counted too. A dial
	 that reached the listener late is therefore in the answer. */
	func dialsArrived() async throws -> Int {
		guard let listener else { throw LoopbackServerError.peerNeverArrived }

		let barrier = try LoopbackBarrier(connectingTo: listener.port)

		return try await barrierGate.wait(for: "the barrier connection to be counted") {
			arrivedFromPorts.firstIndex(of: barrier.localPort)
		}
	}

	private func accept(_ connection: NWConnection) {
		arrivedFromPorts.append(LoopbackNetwork.remotePort(of: connection))
		barrierGate.signal()
		peers.append(connection)
		connection.start(queue: .global())
		drain(connection)
	}

	private func drain(_ connection: NWConnection) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
			guard isComplete == false, error == nil else { return }

			Task {
				await self?.answerUpgrade(on: connection, after: data ?? Data())
				await self?.drain(connection)
			}
		}
	}

	/// Answers the first request head each connection sends, once it is whole.
	private func answerUpgrade(on connection: NWConnection, after data: Data) {
		let key = ObjectIdentifier(connection)

		guard answersWebSocketUpgrade, answeredUpgrades.contains(key) == false else { return }

		upgradeRequests[key, default: Data()].append(data)

		guard let request = upgradeRequests[key], let (head, _) = LoopbackWebSocketFraming.requestHead(in: request) else {
			return
		}

		answeredUpgrades.insert(key)
		upgradeRequests[key] = nil
		connection.send(
			content: LoopbackWebSocketFraming.upgradeResponse(to: head, subprotocol: nil),
			completion: .idempotent
		)
	}
}
