// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network
import Security

/** A WebSocket server on loopback, plain or behind TLS with the self-signed
 test identity, that records everything the host sends it.

 The upgrade and framing are the fixture's own (``LoopbackWebSocketFraming``),
 so the request target, headers and every frame's opcode and mask are visible
 exactly as they crossed the wire. Connections are taken in arrival order, so
 ``dialsArrived()`` can count dials behind a barrier the way the legacy-suite
 listener does. */
actor LoopbackWebSocketServer {
	private let parameters: NWParameters
	private let arrivals: AsyncStream<NWConnection>
	private let arrivalContinuation: AsyncStream<NWConnection>.Continuation
	private let choosesSubprotocol: @Sendable ([String]) -> String?
	private let rejectionStatus: Int?
	private let changes = ArrivalGate()

	private var listener: LoopbackListener?
	private var accepting: Task<Void, Never>?
	private var connections: [NWConnection] = []
	private var arrivedFromPorts: [UInt16] = []
	private var peer: NWConnection?
	private var inbound = Data()

	/// The upgrade request's head, once it has arrived.
	private(set) var requestHead: String?
	/// Every frame the host has sent, unmasked, in order.
	private(set) var frames: [LoopbackWebSocketFraming.ClientFrame] = []

	init(
		secure: Bool,
		choosingSubprotocol choosesSubprotocol: @escaping @Sendable ([String]) -> String? = { $0.first },
		rejectingWith rejectionStatus: Int? = nil
	) throws {
		if secure {
			let options = NWProtocolTLS.Options()
			try sec_protocol_options_set_local_identity(options.securityProtocolOptions, LoopbackNetwork.loopbackIdentity())
			parameters = NWParameters(tls: options)
		} else {
			parameters = .tcp
		}

		(arrivals, arrivalContinuation) = AsyncStream<NWConnection>.makeStream()
		self.choosesSubprotocol = choosesSubprotocol
		self.rejectionStatus = rejectionStatus
	}

	func start() async throws -> UInt16 {
		accepting = Task { [arrivals] in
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
		accepting?.cancel()
		connections.forEach(LoopbackNetwork.close)
		connections.removeAll()
		listener?.stop()
	}

	private func accept(_ connection: NWConnection) {
		arrivedFromPorts.append(LoopbackNetwork.remotePort(of: connection))
		connections.append(connection)
		peer = connection
		inbound.removeAll()
		changes.signal()
		connection.start(queue: .global())
		receiveNext(on: connection)
	}

	private func receiveNext(on connection: NWConnection) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
			Task { await self?.received(data, on: connection, isComplete: isComplete || error != nil) }
		}
	}

	private func received(_ data: Data?, on connection: NWConnection, isComplete: Bool) {
		guard connection === peer else { return }

		if let data {
			inbound.append(data)
		}

		if requestHead == nil, let (head, remainder) = LoopbackWebSocketFraming.requestHead(in: inbound) {
			requestHead = head
			inbound = remainder

			let response = if let rejectionStatus {
				Data("HTTP/1.1 \(rejectionStatus) Refused\r\nContent-Length: 0\r\n\r\n".utf8)
			} else {
				LoopbackWebSocketFraming.upgradeResponse(
					to: head,
					subprotocol: choosesSubprotocol(LoopbackWebSocketFraming.offeredSubprotocols(in: head))
				)
			}

			connection.send(content: response, completion: .idempotent)
		}

		if requestHead != nil {
			frames.append(contentsOf: LoopbackWebSocketFraming.clientFrames(from: &inbound))
		}

		changes.signal()

		if isComplete == false {
			receiveNext(on: connection)
		}
	}

	/// Sends `data` to the upgraded peer and waits until it is written.
	func send(_ data: Data) async throws {
		_ = try await upgradeRequest()

		guard let peer else { throw LoopbackServerError.peerNeverArrived }

		try await LoopbackNetwork.send(data, on: peer)
	}

	/// The upgrade request's head, waiting for it to arrive.
	func upgradeRequest() async throws -> String {
		try await changes.wait(for: "the upgrade request") { requestHead }
	}

	/// The frames received once there are at least `count` of them.
	func frames(count: Int) async throws -> [LoopbackWebSocketFraming.ClientFrame] {
		try await changes.wait(for: "\(count) frames") { frames.count >= count ? frames : nil }
	}

	/// The first frame `matches` accepts, waiting for it to arrive.
	func frame(
		timeout: Duration = LoopbackTimeouts.standard,
		where matches: @Sendable (LoopbackWebSocketFraming.ClientFrame) -> Bool
	) async throws -> LoopbackWebSocketFraming.ClientFrame {
		try await changes.wait(for: "a matching frame", timeout: timeout) { frames.first(where: matches) }
	}

	/** How many connections reached the listener before one the test makes
	 itself, after the host has reported its last event. A connection reaches
	 the listener before any TLS handshake runs, so a refused one counts. */
	func dialsArrived() async throws -> Int {
		guard let listener else { throw LoopbackServerError.peerNeverArrived }

		let barrier = try LoopbackBarrier(connectingTo: listener.port)

		return try await changes.wait(for: "the barrier connection to be counted") {
			arrivedFromPorts.firstIndex(of: barrier.localPort)
		}
	}
}
