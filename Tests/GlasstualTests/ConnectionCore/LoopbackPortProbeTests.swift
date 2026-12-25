// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network
import Testing

/// Tor Browser and the Tor service listen on different ports, and the one that
/// is running has to be found without dialling the server.
@Suite("Loopback port probe", .serialized, .timeLimit(.minutes(1)))
nonisolated struct LoopbackPortProbeTests {
	private static func listener() async throws -> LoopbackListener {
		try await LoopbackListener.start(using: .tcp) { $0.start(queue: .global()) }
	}

	/// A port nothing listens on: one a listener had until a moment ago.
	private static func closedPort() async throws -> UInt16 {
		let listener = try await listener()
		listener.stop()
		while await LoopbackPortProbe.firstAcceptingPort(among: [listener.port]) != nil {
			try await Task.sleep(for: .milliseconds(1))
		}
		return listener.port
	}

	@Test("The first port wins when both accept")
	@concurrent
	func firstPortIsPreferred() async throws {
		let first = try await Self.listener()
		let second = try await Self.listener()
		defer {
			first.stop()
			second.stop()
		}

		#expect(await LoopbackPortProbe.firstAcceptingPort(among: [first.port, second.port]) == first.port)
	}

	@Test("The second port is found when the first refuses")
	@concurrent
	func secondPortIsFound() async throws {
		let closed = try await Self.closedPort()
		let open = try await Self.listener()
		defer { open.stop() }

		#expect(await LoopbackPortProbe.firstAcceptingPort(among: [closed, open.port]) == open.port)
	}

	@Test("No port is found when none accepts")
	@concurrent
	func noPortIsFound() async throws {
		let closed = try await Self.closedPort()

		#expect(await LoopbackPortProbe.firstAcceptingPort(among: [closed]) == nil)
		#expect(await LoopbackPortProbe.firstAcceptingPort(among: []) == nil)
	}
}
