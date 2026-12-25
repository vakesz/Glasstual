// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network

/** A SOCKS5 proxy on loopback that accepts any CONNECT, records what it was
 asked for, and relays to the loopback port it was built with whatever the
 name. A name that cannot resolve therefore still connects, which is what
 shows the host never resolved it itself. */
actor LoopbackSOCKS5Relay {
	nonisolated struct Request: Equatable, Sendable {
		let addressType: UInt8
		let host: String
		let port: UInt16
	}

	/// What a client sent as RFC 1929 credentials.
	nonisolated struct Credentials: Equatable, Sendable {
		let username: String
		let password: String
	}

	private static let usernamePasswordMethod: UInt8 = 0x02

	private let targetPort: UInt16
	private let requiresCredentials: Bool
	private var listener: LoopbackListener?
	private var connections: [NWConnection] = []

	private(set) var requests: [Request] = []
	private(set) var credentials: [Credentials] = []

	init(forwardingTo targetPort: UInt16, requiringCredentials requiresCredentials: Bool = false) {
		self.targetPort = targetPort
		self.requiresCredentials = requiresCredentials
	}

	func start() async throws -> UInt16 {
		let listener = try await LoopbackListener.start(using: .tcp) { [weak self] connection in
			Task { await self?.relay(connection) }
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		connections.forEach { $0.cancel() }
		connections.removeAll()
		listener?.stop()
	}

	private func relay(_ client: NWConnection) async {
		connections.append(client)

		do {
			try await LoopbackNetwork.start(client)
			try await authenticate(client)

			/* Request: version, CONNECT, reserved, address type, address, port. */
			let header = try await [UInt8](LoopbackNetwork.receive(exactly: 4, from: client))
			guard header[0] == 0x05, header[1] == 0x01 else { throw LoopbackServerError.relayRefused }

			let host: String = switch header[3] {
			case 0x01:
				try await LoopbackNetwork.receive(exactly: 4, from: client).map(String.init).joined(separator: ".")
			case 0x03:
				try await receiveText(from: client)
			case 0x04:
				try await LoopbackNetwork.receive(exactly: 16, from: client).map { String($0, radix: 16) }.joined(separator: ":")
			default:
				throw LoopbackServerError.relayRefused
			}

			let portBytes = try await [UInt8](LoopbackNetwork.receive(exactly: 2, from: client))
			requests.append(Request(addressType: header[3], host: host, port: UInt16(portBytes[0]) << 8 | UInt16(portBytes[1])))

			let upstream = try await LoopbackNetwork.connect(to: targetPort)
			connections.append(upstream)
			try await LoopbackNetwork.send(Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]), on: client)

			LoopbackNetwork.pump(from: client, to: upstream)
			LoopbackNetwork.pump(from: upstream, to: client)
		} catch {
			client.cancel()
		}
	}

	/// The greeting: version, method count, methods. Then the RFC 1929
	/// exchange, when this relay asks for one.
	private func authenticate(_ client: NWConnection) async throws {
		let greeting = try await [UInt8](LoopbackNetwork.receive(exactly: 2, from: client))
		let methods = try await LoopbackNetwork.receive(exactly: Int(greeting[1]), from: client)

		guard requiresCredentials else {
			try await LoopbackNetwork.send(Data([0x05, 0x00]), on: client)
			return
		}
		guard methods.contains(Self.usernamePasswordMethod) else {
			try await LoopbackNetwork.send(Data([0x05, 0xFF]), on: client)
			throw LoopbackServerError.relayRefused
		}

		try await LoopbackNetwork.send(Data([0x05, Self.usernamePasswordMethod]), on: client)
		_ = try await LoopbackNetwork.receive(exactly: 1, from: client)
		let username = try await receiveText(from: client)
		let password = try await receiveText(from: client)
		credentials.append(Credentials(username: username, password: password))
		try await LoopbackNetwork.send(Data([0x01, 0x00]), on: client)
	}

	/// Text behind a one-byte length.
	private func receiveText(from client: NWConnection) async throws -> String {
		let length = try await [UInt8](LoopbackNetwork.receive(exactly: 1, from: client))[0]
		guard length > 0 else { return "" }

		guard let text = try await String(
			bytes: LoopbackNetwork.receive(exactly: Int(length), from: client), encoding: .utf8
		) else { throw LoopbackServerError.relayRefused }
		return text
	}
}
