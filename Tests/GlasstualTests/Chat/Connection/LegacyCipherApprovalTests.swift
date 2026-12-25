// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** Suites without forward secrecy are used only for a server the user agreed to
 it for, and nothing is dialled while the question is open. */
@MainActor
@Suite("Legacy cipher suite approval", .timeLimit(.minutes(1)))
struct LegacyCipherApprovalTests {
	private let fixture = ChatEnvironmentFixture()

	init() {
		fixture.output.answersManually = true
	}

	/// Where a redirect or `/conn` leads that no entry of the list names:
	/// another host, and another port of a listed one.
	private nonisolated static let unlistedHosts = ["127.0.0.2", "127.0.0.1"]
	private nonisolated static let unlistedPorts: [UInt16] = [6697, 7000]

	/// A session with two entries for one host, on ports 6690 and 6697, whose
	/// attempt to reach `host` on `port` has just ended with `code`.
	private func refusedSession(
		by host: String = "127.0.0.1",
		port: UInt16 = 6697,
		code: ConnectionErrorCode = .legacyCipherSuitesRequired,
		configure: (inout ConnectionConfig) -> Void = { _ in }
	) -> ServerSession {
		var config = ServerConfig()
		config.autoReconnect = true
		config.serverList = [6690, 6697].map {
			ServerEndpoint(serverAddress: "127.0.0.1", serverPort: $0, prefersSecuredConnection: true)
		}
		let session = ServerSession(config: config, environment: fixture.environment)
		session.sessionCredentials.load = { _ in KeychainSecrets() }
		session.setConnectionTransportForTesting(.connecting)
		session.reconnect.isEnabled = true
		session.endpoints.current = config.serverList.last { $0.serverAddress == host }
		var socketConfig = ConnectionConfig()
		socketConfig.serverAddress = host
		socketConfig.serverPort = port
		socketConfig.connectionPrefersSecuredConnection = true
		configure(&socketConfig)
		session.socket = Connection(config: socketConfig, onSession: session)
		session.connectionDidDisconnect(error: NSError(domain: connectionErrorDomain, code: Int(code.rawValue)))
		return session
	}

	private func question() async throws -> AlertRequest {
		try await Eventually.until("the question") { fixture.output.presentedAlertCompletions.isEmpty == false }
		return try #require(fixture.output.presentedAlerts.last)
	}

	private func answer(_ response: AlertResponse, in session: ServerSession) async throws {
		let completion = try #require(fixture.output.presentedAlertCompletions.last)
		completion(AlertOutcome(response: response, isSuppressed: false))
		try await Eventually.until("the answer to be handled") { session.scheduled.confirmations.isEmpty }
	}

	@Test("The question's default and Escape button is the one that does not connect")
	func questionDefaultsToRefusing() async throws {
		let session = refusedSession()
		let request = try await question()

		#expect(request.escapeButton == .default)
		#expect(request.destructiveButton == .alternate)
		#expect(request.sensitivity == .security)
		#expect(request.keywords == [.default: .cancel, .alternate: .connect])
		#expect(request.accessibilityIdentifier == AccessibilityIdentifier.legacyCipherApproval)
		try await answer(.default, in: session)
	}

	@Test("Nothing reconnects while the question is open, and declining leaves it so")
	func decliningSavesNothing() async throws {
		let session = refusedSession()
		_ = try await question()

		#expect(session.reconnect.isEnabled == false)
		#expect(session.reconnect.timer.isActive == false)
		#expect(session.socket == nil)

		try await answer(.default, in: session)

		#expect(fixture.serverApprovals.approval(forHost: "127.0.0.1", port: 6697) == nil)
		#expect(session.connectionState.canConnect)
		#expect(session.endpoints.pending == nil)
		#expect(session.reconnect.timer.isActive == false)
	}

	@Test("Any other failure asks nothing and reconnects as usual")
	func otherFailuresReconnect() {
		let session = refusedSession(code: .unableToSecure)
		defer { session.cancelReconnect() }

		#expect(session.reconnect.timer.isActive)
		#expect(session.scheduled.confirmations.isEmpty)
	}

	@Test("Connecting remembers the approval and dials the same server, transport and path")
	func acceptingDialsTheSameEndpoint() async throws {
		let transport = ConnectionTransport.webSocket(WebSocketTransportOptions(path: "/irc?token=a", subprotocols: [.text, .binary]))
		let session = refusedSession { $0.transport = transport }
		defer { session.disconnect() }
		_ = try await question()

		try await answer(.alternate, in: session)

		#expect(fixture.serverApprovals.approval(forHost: "127.0.0.1", port: 6697)?.allowsLegacyCipherSuites == true)
		#expect(fixture.serverApprovals.approval(forHost: "127.0.0.1", port: 6690) == nil)
		#expect(session.endpoints.current?.serverPort == 6697, "the entry whose credentials belong to this port")

		try await Eventually.until("the new connection") { session.socket != nil }
		let dialled = try #require(session.socket?.config)
		#expect(dialled.serverAddress == "127.0.0.1")
		#expect(dialled.serverPort == 6697)
		#expect(dialled.connectionPrefersSecuredConnection)
		#expect(dialled.transport == transport)
		#expect(dialled.allowsLegacyCipherSuites)
	}

	@Test(
		"The question says whether the answer is remembered",
		arguments: zip(["127.0.0.1"] + unlistedHosts, [6697] + unlistedPorts)
	)
	func questionSaysWhatIsStored(host: String, port: UInt16) async throws {
		let session = refusedSession(by: host, port: port)
		let body = try await question().body
		let remembered = String(localized: .ServerApprovals.legacyCipherIsRemembered)
		let once = String(localized: .ServerApprovals.legacyCipherAppliesOnce)
		let isListed = host == "127.0.0.1" && port == 6697

		#expect(body.hasSuffix(remembered) == isListed)
		#expect(body.hasSuffix(once) == !isListed)
		try await answer(.default, in: session)
	}

	@Test(
		"An unlisted server's approval is for one connection and is not stored",
		arguments: zip(unlistedHosts, unlistedPorts)
	)
	func unlistedApprovalAppliesOnce(host: String, port: UInt16) async throws {
		let session = refusedSession(by: host, port: port)
		defer { session.disconnect() }
		_ = try await question()

		try await answer(.alternate, in: session)
		try await Eventually.until("the approved connection") { session.socket != nil }

		#expect(session.socket?.config.serverAddress == host)
		#expect(session.socket?.config.serverPort == port)
		#expect(session.socket?.config.allowsLegacyCipherSuites == true)
		#expect(fixture.serverApprovals.approval(forHost: host, port: port) == nil)

		session.disconnect()
		/* The connection service may take its whole five-second close deadline on
		 a busy machine, so the wait is longer than that. */
		try await Eventually.until(timeout: .seconds(15), "the approved connection to end") {
			session.connectionState.canConnect
		}
		session.endpoints.pending = PendingIRCEndpoint(
			host: host, port: port, secured: true, origin: nil, reason: .userCommand
		)
		session.connect()
		try await Eventually.until("the later connection") { session.socket != nil }

		#expect(session.socket?.config.serverAddress == host)
		#expect(session.socket?.config.serverPort == port)
		#expect(session.socket?.config.allowsLegacyCipherSuites == false)
	}

	@Test("A server that left the list while the question was open is not remembered")
	func serverRemovedWhileAsking() async throws {
		let session = refusedSession()
		defer { session.disconnect() }
		_ = try await question()
		session.config.serverList = [ServerEndpoint(serverAddress: "irc.example.org")]

		try await answer(.alternate, in: session)

		#expect(fixture.serverApprovals.approval(forHost: "127.0.0.1", port: 6697) == nil)
	}

	@Test("Permission for one attempt does not follow it to another endpoint")
	func permissionStaysWithItsEndpoint() async throws {
		let session = refusedSession(code: .unableToSecure)
		session.cancelReconnect()
		defer { session.disconnect() }

		session.connect(allowsLegacyCipherSuites: true)
		try await Eventually.until("the connection") { session.socket != nil }

		#expect(session.socket?.config.allowsLegacyCipherSuites == false)
	}

	@Test("Permission for one attempt holds beside a saved certificate, and never under strict transport security")
	func permissionForOneAttempt() {
		fixture.serverApprovals.rememberCertificate(
			fingerprint: Data(repeating: 1, count: 32), forHost: "127.0.0.1", port: 6697
		)
		let session = ServerSession(config: ServerConfig(), environment: fixture.environment)
		for requiresTrustedCertificate in [false, true] {
			var config = ConnectionConfig()
			config.serverAddress = "127.0.0.1"
			config.serverPort = 6697
			config.allowsLegacyCipherSuites = true
			config.connectionRequiresTrustedCertificate = requiresTrustedCertificate
			let connection = Connection(
				config: config, onSession: session, closeClock: .continuous, recordTermination: { _ in },
				makeService: { NSXPCConnection(serviceName: "test.glasstual.unavailable-service") }
			)

			connection.open()

			#expect(connection.config.allowsLegacyCipherSuites == !requiresTrustedCertificate)
		}
	}

	@Test("An answer that comes after the user connected again changes nothing")
	func staleAnswerIsIgnored() async throws {
		let session = refusedSession()
		_ = try await question()
		session.setConnectionTransportForTesting(.connected)

		try await answer(.alternate, in: session)

		#expect(fixture.serverApprovals.approval(forHost: "127.0.0.1", port: 6697) == nil)
		#expect(session.endpoints.pending == nil)
		session.setConnectionTransportForTesting(.idle)
	}

	@Test("Strict transport security never uses a saved approval")
	func strictTransportSecurityIgnoresApprovals() {
		fixture.serverApprovals.allowLegacyCipherSuites(forHost: "127.0.0.1", port: 6697)
		fixture.serverApprovals.rememberCertificate(
			fingerprint: Data(repeating: 1, count: 32), forHost: "127.0.0.1", port: 6697
		)
		let session = ServerSession(config: ServerConfig(), environment: fixture.environment)
		for requiresTrustedCertificate in [false, true] {
			var config = ConnectionConfig()
			config.serverAddress = "127.0.0.1"
			config.serverPort = 6697
			config.connectionRequiresTrustedCertificate = requiresTrustedCertificate
			let connection = Connection(
				config: config, onSession: session, closeClock: .continuous, recordTermination: { _ in },
				makeService: { NSXPCConnection(serviceName: "test.glasstual.unavailable-service") }
			)

			connection.open()

			#expect(connection.config.allowsLegacyCipherSuites == !requiresTrustedCertificate)
			#expect((connection.config.acceptedCertificateFingerprint == nil) == requiresTrustedCertificate)
		}
	}
}
