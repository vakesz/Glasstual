// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Security
import Testing

/** The legacy fallback, driven end to end through the real XPC service and a
 real TLS handshake.

 What the application asks for is the modern list on every dial, and whether the
 user has agreed to the legacy ones. Whether a second dial happens is decided
 inside the transport, so the listener's dial count is what says it did. */
@Suite("Legacy cipher-suite fallback over loopback TLS", .serialized)
nonisolated struct LegacyCipherSuiteFallbackLoopbackTests {
	private struct Outcome {
		var negotiatedSuite: tls_ciphersuite_t?
		var disconnection: ConnectionHostHarness.Disconnection?
		var dialCount = 0
		var trustRequested = false
	}

	private enum SecuredAction {
		case finish, sendOverlongLine, close
	}

	@Test("A server that offers only legacy suites is reached by the second dial")
	@concurrent
	func legacyOnlyServerIsReachedByTheFallback() async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C], // TLS_RSA_WITH_AES_128_GCM_SHA256
			validatingCertificateChain: false
		)

		let suite = try #require(outcome.negotiatedSuite, "the connection never secured itself")

		#expect(SecureTransportSupport.isCipherSuiteLegacy(suite))
		#expect(outcome.dialCount == 2, "the transport dialled \(outcome.dialCount) times")
	}

	@Test("A wss server that offers only legacy suites is reached by the second dial, which rebuilds the upgrade")
	@concurrent
	func legacyOnlyWebSocketServerIsReachedByTheFallback() async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C], // TLS_RSA_WITH_AES_128_GCM_SHA256
			validatingCertificateChain: false,
			transport: .webSocket(WebSocketTransportOptions())
		)

		let suite = try #require(outcome.negotiatedSuite, "the connection never secured itself")

		#expect(SecureTransportSupport.isCipherSuiteLegacy(suite))
		#expect(outcome.dialCount == 2, "the transport dialled \(outcome.dialCount) times")
	}

	@Test("A connection pinned by STS is never retried with the legacy suites", arguments: [false, true])
	@concurrent
	func pinnedConnectionIsNotRetried(webSocket: Bool) async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C],
			validatingCertificateChain: false,
			requiringTrustedCertificate: true,
			transport: webSocket ? .webSocket(WebSocketTransportOptions()) : .stream
		)

		#expect(outcome.negotiatedSuite == nil)
		let error = try #require(outcome.disconnection?.error, "the failure was never reported")
		#expect(error.code != Int(ConnectionErrorCode.legacyCipherSuitesRequired.rawValue), "STS leaves nothing to agree to")
		#expect(outcome.dialCount == 1, "the transport dialled \(outcome.dialCount) times")
	}

	@Test(
		"Without the user's agreement the legacy suites are never offered, and the failure says so",
		arguments: [CipherSuiteCollection.system, .modern, .intermediate]
	)
	@concurrent
	func legacySuitesNeedAgreement(collection: CipherSuiteCollection) async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C],
			validatingCertificateChain: false,
			cipherSuites: collection,
			allowingLegacyCipherSuites: false
		)

		#expect(outcome.negotiatedSuite == nil)
		#expect(outcome.dialCount == 1, "the transport dialled \(outcome.dialCount) times")
		let error = try #require(outcome.disconnection?.error)
		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.legacyCipherSuitesRequired.rawValue))
	}

	@Test("Repeated default-system retries reach a TLS 1.2 static RSA server")
	@concurrent
	func systemDefaultReachesLegacyOnlyServer() async throws {
		for attempt in 1 ... 8 {
			let outcome = try await Self.dial(
				serverOffering: [0x009D], // TLS_RSA_WITH_AES_256_GCM_SHA384
				validatingCertificateChain: false,
				cipherSuites: .system
			)

			let suite = try #require(outcome.negotiatedSuite, "attempt \(attempt) never secured itself")

			#expect(SecureTransportSupport.isCipherSuiteLegacy(suite))
			#expect(outcome.dialCount == 2, "attempt \(attempt) dialled \(outcome.dialCount) times")
		}
	}

	@Test("A server that agrees on nothing is dialled twice, then reported")
	@concurrent
	func aServerThatAgreesOnNothingIsNotDialledForever() async throws {
		/* An ECDSA suite against an RSA identity: the listener can satisfy it no
		 more than it can satisfy the modern list, so both dials fail. */
		let outcome = try await Self.dial(
			serverOffering: [0xC00A], // TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA
			validatingCertificateChain: false
		)

		#expect(outcome.negotiatedSuite == nil)
		#expect(outcome.disconnection?.error != nil, "the failure was never reported")
		#expect(outcome.dialCount == 2, "the transport dialled \(outcome.dialCount) times")
	}

	/** The listener's certificate is self-signed, so the application is asked and
	 says no. The handshake had already reached the certificate, which means a
	 suite was agreed on, so there is nothing for the fallback to try -- and a
	 peer that can force a handshake failure must not be able to turn a refused
	 certificate into a second attempt. */
	@Test("A refused certificate is never answered with a second dial")
	@concurrent
	func aRefusedCertificateIsNotRetried() async throws {
		let outcome = try await Self.dial(
			serverOffering: [0xC030], // TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384
			validatingCertificateChain: true
		)

		#expect(outcome.trustRequested, "the chain was never put in front of the application")
		#expect(outcome.negotiatedSuite == nil)
		#expect(outcome.dialCount == 1, "the transport dialled \(outcome.dialCount) times")

		let error = try #require(outcome.disconnection?.error)

		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.badCertificate.rawValue))
	}

	@Test("A protocol failure after a successful fallback retains its actual error")
	@concurrent
	func establishedFallbackReportsItsOwnFailure() async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C],
			validatingCertificateChain: false,
			afterSecuring: .sendOverlongLine
		)

		#expect(outcome.negotiatedSuite != nil)
		#expect(outcome.dialCount == 2)
		let error = try #require(outcome.disconnection?.error)
		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.other.rawValue))
	}

	@Test("Rejecting the fallback peer's certificate retains the certificate error")
	@concurrent
	func fallbackCertificateRejectionIsReported() async throws {
		let outcome = try await Self.dial(serverOffering: [0x009C], validatingCertificateChain: true)

		#expect(outcome.trustRequested)
		#expect(outcome.negotiatedSuite == nil)
		#expect(outcome.dialCount == 2)
		let error = try #require(outcome.disconnection?.error)
		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.badCertificate.rawValue))
	}

	@Test("Closing an established fallback reports a clean disconnect")
	@concurrent
	func establishedFallbackClosesCleanly() async throws {
		let outcome = try await Self.dial(
			serverOffering: [0x009C],
			validatingCertificateChain: false,
			afterSecuring: .close
		)

		#expect(outcome.negotiatedSuite != nil)
		#expect(outcome.dialCount == 2)
		let disconnection = try #require(outcome.disconnection)
		#expect(disconnection.error == nil)
	}

	// MARK: - The harness

	/// Dials a listener offering `suites` and reports how the attempt ended. A
	/// certificate the application is asked about is refused.
	private static func dial(
		serverOffering suites: [UInt16],
		validatingCertificateChain: Bool,
		cipherSuites: CipherSuiteCollection = .modern,
		requiringTrustedCertificate: Bool = false,
		allowingLegacyCipherSuites: Bool = true,
		transport: ConnectionTransport = .stream,
		afterSecuring: SecuredAction = .finish
	) async throws -> Outcome {
		let server = try LegacyCipherSuiteListener(offering: suites, answeringWebSocketUpgrade: transport != .stream)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		var config = ConnectionHostHarness.config(port: port, secure: true)
		config.connectionShouldValidateCertificateChain = validatingCertificateChain
		config.connectionRequiresTrustedCertificate = requiringTrustedCertificate
		config.cipherSuites = cipherSuites
		config.allowsLegacyCipherSuites = allowingLegacyCipherSuites
		config.transport = transport

		return try await ConnectionHostHarness.run(config) { harness in
			var outcome = Outcome()

			let events = try await harness.events(until: "how the dial ended") { event in
				if case let .requestTrust(answer) = event {
					answer(false)
				}
				return event.isSecured || event.isDisconnect
			}
			outcome.trustRequested = events.contains(where: \.isTrustRequest)

			switch events.last {
			case let .didSecure(security)?:
				outcome.negotiatedSuite = security.cipherSuite
				switch afterSecuring {
				case .finish:
					break
				case .sendOverlongLine:
					try await server.sendOverlongLine()
					outcome.disconnection = try await harness.untilDisconnected()
				case .close:
					harness.host.close()
					outcome.disconnection = try await harness.untilDisconnected()
				}
			case let .didDisconnect(error)?:
				outcome.disconnection = .init(error: error as NSError?)
			default:
				break
			}

			harness.host.close()

			/* A dial the transport gave up on can reach the listener's handler a
			 moment later. A dial made by the test, after the host has finished, is
			 counted behind any such dial, so the count it reports is final. */
			outcome.dialCount = try await server.dialsArrived()

			return outcome
		}
	}
}
