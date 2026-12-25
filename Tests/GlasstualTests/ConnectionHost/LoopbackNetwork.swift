// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation
import Network
import Security

nonisolated enum LoopbackServerError: Error {
	case peerNeverArrived
	case identityMissing(String)
	case identityUnreadable(OSStatus)
	case timedOut(String)
	case relayRefused
}

/** A checked cast that stays checked. A conditional downcast to a
 CoreFoundation type is rejected outright; behind a generic parameter the same
 cast is the ordinary dynamic one. */
private nonisolated func dynamicCast<Value>(_ value: Any) -> Value? { // nonisolated: pure
	value as? Value
}

/** A plain TCP connection a test opens behind every dial the host made.

 The kernel completes a loopback connect, and queues it for the listener, before
 `connect` returns, and it names the local port at once. A listener that takes
 connections in arrival order has therefore been handed every earlier dial by the
 time it is handed this one. */
final nonisolated class LoopbackBarrier: Sendable { // nonisolated: immutable
	let localPort: UInt16
	private let descriptor: Int32

	init(connectingTo port: UInt16) throws {
		let descriptor = socket(AF_INET, SOCK_STREAM, 0)
		guard descriptor >= 0 else { throw Self.lastError }

		var address = sockaddr_in()
		var length = socklen_t(MemoryLayout<sockaddr_in>.size)
		address.sin_len = UInt8(length)
		address.sin_family = sa_family_t(AF_INET)
		address.sin_port = port.bigEndian
		address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian

		let status = withUnsafeMutablePointer(to: &address) { pointer in
			pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
				connect(descriptor, address, length) == 0 && getsockname(descriptor, address, &length) == 0
			}
		}
		guard status else {
			let error = Self.lastError
			Darwin.close(descriptor)
			throw error
		}

		self.descriptor = descriptor
		localPort = UInt16(bigEndian: address.sin_port)
	}

	deinit {
		Darwin.close(descriptor)
	}

	private static var lastError: POSIXError {
		POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
	}
}

/// The plumbing the loopback fixtures share: identities, awaiting a
/// connection's readiness, exact reads, sends, and copying one connection into
/// another.
nonisolated enum LoopbackNetwork {
	/// Swift Testing suites are structs, so there is no test class to hand to
	/// `Bundle(for:)`.
	private final class Anchor {}

	/// The self-signed `127.0.0.1` and `localhost` identity in `Tests/Corpora/TLS`.
	static func loopbackIdentity() throws -> sec_identity_t {
		guard let identity = try sec_identity_create(identity(named: "LoopbackTestIdentity")) else {
			throw LoopbackServerError.identityUnreadable(errSecInternalError)
		}

		return identity
	}

	/// An identity in `Tests/Corpora/TLS`, read to memory only: a test fixture
	/// has no business in anyone's keychain.
	static func identity(named name: String) throws -> SecIdentity {
		guard let url = Bundle(for: Anchor.self).url(forResource: name, withExtension: "p12") else {
			throw LoopbackServerError.identityMissing(name)
		}

		let options: [String: Any] = [
			kSecImportExportPassphrase as String: "glasstual",
			kSecImportToMemoryOnly as String: kCFBooleanTrue as Any,
		]

		var imported: CFArray?
		let status = try SecPKCS12Import(Data(contentsOf: url) as CFData, options as CFDictionary, &imported)

		guard status == errSecSuccess,
		      let items = imported as? [[String: Any]],
		      let value = items.first?[kSecImportItemIdentity as String],
		      let identity: SecIdentity = dynamicCast(value)
		else {
			throw LoopbackServerError.identityUnreadable(status)
		}

		return identity
	}

	/// The port `connection` was dialled from, or 0 when it has none.
	static func remotePort(of connection: NWConnection) -> UInt16 {
		guard case let .hostPort(_, port) = connection.endpoint else { return 0 }
		return port.rawValue
	}

	/** Cancels `connection` unless it has already failed, when it is over.

	 Cancelling one whose TLS handshake failed makes Network.framework ask the
	 dead connection for its endpoints and metadata, and log that as an error. */
	static func close(_ connection: NWConnection) {
		if case .failed = connection.state {
			return
		}
		connection.cancel()
	}

	/// Starts `connection` and waits for it to become ready.
	static func start(_ connection: NWConnection) async throws {
		let (states, continuation) = AsyncStream<NWConnection.State>.makeStream()
		connection.stateUpdateHandler = { continuation.yield($0) }
		connection.start(queue: .global())

		for await state in states {
			switch state {
			case .ready:
				return
			case .failed, .cancelled, .waiting:
				throw LoopbackServerError.relayRefused
			default:
				continue
			}
		}
	}

	/// Reads exactly `count` bytes.
	static func receive(exactly count: Int, from connection: NWConnection) async throws -> Data {
		try await withCheckedThrowingContinuation { continuation in
			connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
				if let data, data.count == count {
					continuation.resume(returning: data)
				} else {
					continuation.resume(throwing: error ?? LoopbackServerError.relayRefused)
				}
			}
		}
	}

	/// Reads whatever arrives next, up to 64 KiB.
	static func receiveSome(from connection: NWConnection) async throws -> Data {
		try await withCheckedThrowingContinuation { continuation in
			connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
				if let data, data.isEmpty == false {
					continuation.resume(returning: data)
				} else {
					continuation.resume(throwing: error ?? LoopbackServerError.relayRefused)
				}
			}
		}
	}

	/// Sends `data` and waits until the transport has taken it.
	static func send(
		_ data: Data,
		context: NWConnection.ContentContext = .defaultMessage,
		on connection: NWConnection
	) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			connection.send(content: data, contentContext: context, completion: .contentProcessed { error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			})
		}
	}

	/// Connects to `port` on loopback.
	static func connect(to port: UInt16) async throws -> NWConnection {
		guard let port = NWEndpoint.Port(rawValue: port) else { throw LoopbackServerError.relayRefused }

		let connection = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
		try await start(connection)

		return connection
	}

	/// Copies everything `source` reads into `sink`, and ends `sink` with it.
	static func pump(from source: NWConnection, to sink: NWConnection) {
		source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
			if let data, data.isEmpty == false {
				sink.send(content: data, completion: .idempotent)
			}

			guard isComplete == false, error == nil else {
				sink.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)

				return
			}

			pump(from: source, to: sink)
		}
	}
}
