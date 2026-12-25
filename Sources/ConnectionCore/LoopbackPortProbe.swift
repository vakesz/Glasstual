// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network

/** Finds which of several loopback ports a local service listens on.

 A dial through a proxy that is not running fails the same way as a target the
 proxy could not reach, so the port is settled before the dial rather than by
 trying each in turn. */
public nonisolated enum LoopbackPortProbe {
	/// The first of `ports` that accepts a TCP connection on `127.0.0.1`,
	/// waiting no longer than `timeout` for each.
	public static func firstAcceptingPort(
		among ports: [UInt16],
		timeout: Duration = .seconds(2)
	) async -> UInt16? {
		for port in ports {
			guard await accepts(port, timeout: timeout) else { continue }
			return port
		}
		return nil
	}

	private static func accepts(_ port: UInt16, timeout: Duration) async -> Bool {
		let parameters = NWParameters.tcp
		parameters.preferNoProxies = true
		let connection = NWConnection(
			host: .ipv4(.loopback),
			port: NWEndpoint.Port(integerLiteral: port),
			using: parameters
		)
		let (answers, answer) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))

		connection.stateUpdateHandler = { state in
			switch state {
			case .ready:
				answer.yield(true)
				answer.finish()
			case .waiting, .failed, .cancelled:
				/* A refused loopback port parks the connection in `waiting`. */
				answer.finish()
			default:
				break
			}
		}
		connection.start(queue: .global(qos: .userInitiated))
		let deadline = Task {
			try? await Task.sleep(for: timeout, clock: .continuous)
			answer.finish()
		}
		defer {
			deadline.cancel()
			connection.cancel()
		}

		for await accepted in answers {
			return accepted
		}
		return false
	}
}
