// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Testing

/// `wss` puts the certificate in front of the upgrade: nothing the server could
/// read is sent before it is trusted.
@Suite("WebSocket transport over loopback TLS", .serialized)
nonisolated struct WebSocketSecureLoopbackTests {
	@Test("wss: the trust prompt guards the upgrade, and an accepted certificate reports what was negotiated")
	@concurrent
	func secureTrustAccepted() async throws {
		let server = try LoopbackWebSocketServer(secure: true)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port, secure: true, address: "localhost")) { harness in
			let subprotocol = try await harness.untilNegotiated(trusting: true)
			#expect(subprotocol == "text.ircv3.net")
			let trustRequests = harness.log.filter(\.isTrustRequest)
			#expect(trustRequests.count == 1)

			let events = try await harness.events(until: "the secured event") { $0.isSecured || $0.isDisconnect }
			guard case let .didSecure(security)? = events.last else {
				Issue.record("the connection never reported itself secured")
				return
			}

			#expect(security.protocolVersion.rawValue >= SecureTransportSupport.minimumProtocolType.rawValue)
			#expect(security.cipherSuite != tlsCipherSuiteUnknown)
			#expect(try await LoopbackWebSocketFraming.header("Host", in: server.upgradeRequest()) == "localhost:\(port)")
		}
	}

	@Test("wss: a declined certificate fails the dial before any upgrade request is sent")
	@concurrent
	func secureTrustDeclined() async throws {
		let server = try LoopbackWebSocketServer(secure: true)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		try await ConnectionHostHarness.run(.webSocket(port: port, secure: true)) { harness in
			try await harness.events(until: "the trust prompt") { event in
				if case let .requestTrust(answer) = event {
					answer(false)
				}
				return event.isTrustRequest || event.isDisconnect
			}

			let error = try #require(try await harness.untilDisconnected().error)
			#expect(error.domain == connectionErrorDomain)
			#expect(error.code == Int(ConnectionErrorCode.badCertificate.rawValue))
			#expect(harness.log.contains(where: \.isConnect) == false)
			#expect(await server.requestHead == nil)
		}
	}

	@Test("wss under STS: an untrusted certificate fails without a prompt and without a second dial")
	@concurrent
	func secureUnderSTS() async throws {
		let server = try LoopbackWebSocketServer(secure: true)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		var config = ConnectionConfig.webSocket(port: port, secure: true)
		config.connectionRequiresTrustedCertificate = true
		try await ConnectionHostHarness.run(config) { harness in
			let error = try #require(try await harness.untilDisconnected().error)
			#expect(error.code == Int(ConnectionErrorCode.badCertificate.rawValue))
			#expect(harness.log.contains(where: \.isTrustRequest) == false)
			#expect(await server.requestHead == nil)
			#expect(try await server.dialsArrived() == 1)
		}
	}

	@Test("wss: a configured client identity that cannot be found fails closed")
	@concurrent
	func missingClientIdentityFailsClosed() async throws {
		let server = try LoopbackWebSocketServer(secure: true)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		var config = ConnectionConfig.webSocket(port: port, secure: true)
		config.identityClientSideCertificate = Data([0, 1, 2])
		try await ConnectionHostHarness.run(config) { harness in
			let outcome = try await harness.untilDisconnected()
			#expect(outcome.error != nil)
			#expect(harness.log.contains(where: \.isConnect) == false)
			#expect(await server.requestHead == nil)
		}
	}
}
