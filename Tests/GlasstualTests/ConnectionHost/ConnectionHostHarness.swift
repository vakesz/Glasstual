// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual

/** One connection through the real XPC service, and what it reported.

 A deadline ends the event stream if a test stops hearing anything, so a
 regression fails instead of hanging. ``run(_:timeout:withholdingAcknowledgements:perform:)``
 closes the connection and invalidates the service whichever way the test ends. */
nonisolated struct ConnectionHostHarness {
	enum Failure: Error, CustomStringConvertible {
		case serviceUnavailable
		case streamEnded(waitingFor: String)

		var description: String {
			switch self {
			case .serviceUnavailable: "The connection host did not vend its proxy"
			case let .streamEnded(description): "The connection host never reported \(description)"
			}
		}
	}

	/// What the host reported on its way to a disconnect.
	struct Disconnection {
		var lines: [Data] = []
		var error: NSError?
		var closedReadStream = false

		var text: [String] {
			ConnectionHostHarness.strings(lines)
		}
	}

	let host: any RemoteConnectionServerProtocol
	private let service: NSXPCConnection
	private let deadline: Task<Void, Never>
	private var iterator: AsyncStream<ConnectionHostEvent>.AsyncIterator

	/// Every event read so far, in order.
	private(set) var log: [ConnectionHostEvent] = []

	private init(timeout: Duration, withholdingAcknowledgements: Bool) throws {
		let (events, continuation) = AsyncStream<ConnectionHostEvent>.makeStream()

		service = NSXPCConnection(serviceName: "com.vakesz.glasstual.IRCConnectionHost")
		service.remoteObjectInterface = RemoteConnectionInterface.server()
		service.exportedInterface = RemoteConnectionInterface.client()
		service.exportedObject = RecordingConnectionClient(
			events: continuation,
			withholdsAcknowledgements: withholdingAcknowledgements
		)
		service.resume()

		guard let host = service.remoteObjectProxy as? RemoteConnectionServerProtocol else {
			service.invalidate()
			throw Failure.serviceUnavailable
		}

		self.host = host
		iterator = events.makeAsyncIterator()
		deadline = Task {
			try? await Task.sleep(for: timeout, clock: .continuous)
			continuation.finish()
		}
	}

	/// Opens `config` through the service, runs `body` and tears both down.
	static func run<Result>(
		_ config: ConnectionConfig,
		timeout: Duration = LoopbackTimeouts.standard,
		withholdingAcknowledgements: Bool = false,
		perform body: (inout ConnectionHostHarness) async throws -> Result
	) async throws -> Result {
		var harness = try ConnectionHostHarness(
			timeout: timeout,
			withholdingAcknowledgements: withholdingAcknowledgements
		)
		defer {
			harness.deadline.cancel()
			harness.host.close()
			harness.service.invalidate()
		}
		harness.host.open(with: ConnectionConfigEnvelope(config: config))
		return try await body(&harness)
	}

	static func config(port: UInt16, secure: Bool = false, address: String = "127.0.0.1") -> ConnectionConfig {
		var config = ConnectionConfig()
		config.serverAddress = address
		config.serverPort = port
		config.connectionPrefersSecuredConnection = secure
		config.connectionShouldValidateCertificateChain = true
		return config
	}

	static func strings(_ lines: [Data]) -> [String] {
		lines.map { String(bytes: $0, encoding: .utf8) ?? "<not UTF-8: \($0.count) bytes>" }
	}

	/// Drops the XPC connection without closing it, the way a client that dies does.
	func invalidateService() {
		service.invalidate()
	}

	func send(_ line: String, bypassQueue: Bool = false) {
		host.send(Data((line + "\r\n").utf8), bypassQueue: bypassQueue)
	}

	/// What the host exports for the certificate prompt.
	func exportedTrust() async throws -> SecureConnectionInformation {
		let (replies, continuation) = AsyncStream<SecureConnectionInformation>.makeStream()
		host.exportSecureConnectionInformation { information in
			continuation.yield(information)
			continuation.finish()
		}

		let information = await Eventually.withUnisolatedDeadline(.seconds(10), onExpiry: { continuation.finish() }, perform: {
			await replies.first { _ in true }
		})
		guard let information else {
			throw Failure.streamEnded(waitingFor: "the exported certificate chain")
		}
		return information
	}

	/// Reads the next event, or `nil` once the deadline has passed.
	mutating func next() async -> ConnectionHostEvent? {
		let event = await iterator.next(isolation: #isolation)
		if let event {
			log.append(event)
		}
		return event
	}

	/// Reads events up to and including the first `stop` accepts.
	@discardableResult
	mutating func events(
		until description: String,
		_ stop: (ConnectionHostEvent) -> Bool
	) async throws -> [ConnectionHostEvent] {
		var read: [ConnectionHostEvent] = []

		while let event = await next() {
			read.append(event)

			if stop(event) {
				return read
			}
		}

		throw Failure.streamEnded(waitingFor: description)
	}

	/// Reads events until the connection is up; a disconnect before that throws.
	mutating func untilConnected() async throws {
		let events = try await events(until: "the connection up") { $0.isConnect || $0.isDisconnect }

		if case let .didDisconnect(error)? = events.last {
			throw error ?? Failure.streamEnded(waitingFor: "the connection up, before disconnecting")
		}
	}

	/// Reads events until the WebSocket upgrade is reported, answering any trust
	/// prompt with `trusting`.
	mutating func untilNegotiated(trusting: Bool = true) async throws -> String? {
		let events = try await events(until: "the upgrade") { event in
			if case let .requestTrust(answer) = event {
				answer(trusting)
			}

			return event.isNegotiation || event.isDisconnect
		}

		guard case let .didNegotiate(subprotocol)? = events.last else {
			throw Failure.streamEnded(waitingFor: "the upgrade, before \(events)")
		}

		return subprotocol
	}

	/// The lines received until `count` have arrived, and how many batches
	/// they came in.
	mutating func lines(count: Int) async throws -> (lines: [Data], batches: Int) {
		var lines: [Data] = []
		var batches = 0

		try await events(until: "\(count) lines") { event in
			if case let .didReceive(batch) = event {
				lines.append(contentsOf: batch)
				batches += 1
			}

			return lines.count >= count || event.isDisconnect
		}

		return (lines, batches)
	}

	/// Reads to the disconnect, collecting the lines received on the way and
	/// the error it carried.
	mutating func untilDisconnected() async throws -> Disconnection {
		let events = try await events(until: "the disconnect") { $0.isDisconnect }
		var outcome = Disconnection()

		for event in events {
			switch event {
			case let .didReceive(batch):
				outcome.lines.append(contentsOf: batch)
			case .didCloseReadStream:
				outcome.closedReadStream = true
			case let .didDisconnect(disconnectError):
				outcome.error = disconnectError as NSError?
			default:
				break
			}
		}

		return outcome
	}
}
