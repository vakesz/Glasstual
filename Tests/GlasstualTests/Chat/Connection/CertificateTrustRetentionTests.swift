// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Security
import Synchronization
import Testing

/** What an answer to the certificate panel leaves behind. A certificate is
 remembered only when the user continued, and only for a server in the list,
 where they can find it again and forget it. */
@MainActor
@Suite("Certificate trust retention", .timeLimit(.minutes(1)))
struct CertificateTrustRetentionTests {
	/// Answers every panel at once and records what the panel said it stores.
	private final class AnsweringPresenter: CertificatePresenting {
		let answer: Bool
		private(set) var retentions: [CertificateTrustRetention] = []

		init(answer: Bool) {
			self.answer = answer
		}

		func beginTrustRequest(
			retention: CertificateTrustRetention,
			decided: @escaping (Bool) -> Void
		) -> CertificateTrustRequest {
			retentions.append(retention)
			let answer = answer
			return CertificateTrustRequest(present: { _, decide in
				decide(answer)
				return {}
			}, decided: decided)
		}

		func presentSummary(for _: SecureConnectionInformation) {}
		func presentChain(_: SecTrust, title _: String, closeButton _: String) {}
	}

	/// A connection service that knows one certificate and opens nothing.
	private final nonisolated class CertificateService: // nonisolated: xpc-shim
		NSObject, RemoteConnectionServerProtocol, NSXPCListenerDelegate
	{
		func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
			connection.exportedInterface = RemoteConnectionInterface.server()
			connection.exportedObject = self
			connection.resume()
			return true
		}

		func exportSecureConnectionInformation(_ receiver: @escaping SecureConnectionInformationReceiver) {
			receiver(SecureConnectionInformation(
				serverName: "irc.example.test",
				protocolVersion: .TLSv13,
				cipherSuite: tlsCipherSuiteUnknown,
				certificateChain: [CertificateTrustRetentionTests.certificateBytes],
				trustFailureDescription: nil
			))
		}

		func open(with _: ConnectionConfigEnvelope) {}
		func close() {}
		func send(_: Data) {}
		func send(_: Data, bypassQueue _: Bool) {}
		func enforceFloodControl() {}
		func clearSendQueue() {}
	}

	private nonisolated static let certificateBytes = Data("certificate the user saw".utf8)

	private struct Outcome {
		/// What the connection service was told.
		let trusted: Bool
		/// What the panel announced.
		let retentions: [CertificateTrustRetention]
		/// What is remembered afterwards.
		let fingerprint: Data?
	}

	/// Asks about ``certificateBytes``.
	/// The connection goes to port 6697. `listedPort` is the port the server
	/// list names for the host, or nil when it does not name the host.
	private func ask(continuing: Bool, listedPort: UInt16?, remembered: Data? = nil) async throws -> Outcome {
		let approvals = ServerApprovalStore(userDefaults: nil)
		if let remembered {
			approvals.rememberCertificate(fingerprint: remembered, forHost: "irc.example.test", port: 6697)
		}
		let presenter = AnsweringPresenter(answer: continuing)
		var sessionConfig = ServerConfig()
		if let listedPort {
			sessionConfig.serverList = [ServerEndpoint(serverAddress: "IRC.example.test.", serverPort: listedPort)]
		}
		let session = ServerSession(config: sessionConfig, environment: ChatEnvironment(
			settings: .current(), services: ChatServices(certificates: presenter, serverApprovals: approvals)
		))
		session.setConnectionTransportForTesting(.connecting)
		session.endpoints.current = sessionConfig.serverList.first
		let service = CertificateService()
		let listener = NSXPCListener.anonymous()
		listener.delegate = service
		listener.resume()
		defer { listener.invalidate() }

		var config = ConnectionConfig()
		config.serverAddress = "irc.example.test"
		config.serverPort = 6697
		let endpoint = listener.endpoint
		let connection = Connection(
			config: config, onSession: session, closeClock: .continuous, recordTermination: { _ in },
			makeService: { NSXPCConnection(listenerEndpoint: endpoint) }
		)
		session.socket = connection
		connection.open()
		defer {
			connection.invalidateProcess()
			session.socket = nil
		}

		let answer = Mutex<Bool?>(nil)
		connection.requestCertificateTrust { trusted in answer.withLock { $0 = trusted } }
		try await Eventually.until("the answer") { answer.withLock { $0 } != nil }
		let trusted = answer.withLock { $0 == true }
		let fingerprint = approvals.approval(forHost: "irc.example.test", port: 6697)?.certificateFingerprint
		return Outcome(trusted: trusted, retentions: presenter.retentions, fingerprint: fingerprint)
	}

	@Test("Continuing remembers the certificate that was shown")
	func continuingRemembers() async throws {
		let result = try await ask(continuing: true, listedPort: 6697)

		#expect(result.trusted)
		#expect(result.retentions == [.remembered])
		#expect(result.fingerprint == ServerTrustEvaluation.fingerprint(ofCertificate: Self.certificateBytes))
	}

	@Test("Continuing with another certificate replaces the remembered one")
	func continuingReplaces() async throws {
		let result = try await ask(continuing: true, listedPort: 6697, remembered: Data(repeating: 7, count: 32))

		#expect(result.trusted)
		#expect(result.retentions == [.replacesRemembered])
		#expect(result.fingerprint == ServerTrustEvaluation.fingerprint(ofCertificate: Self.certificateBytes))
	}

	@Test("Refusing leaves what was remembered, and the connection, as they were")
	func refusingStoresNothing() async throws {
		let earlier = Data(repeating: 7, count: 32)
		let result = try await ask(continuing: false, listedPort: 6697, remembered: earlier)

		#expect(result.trusted == false)
		#expect(result.fingerprint == earlier)
	}

	@Test(
		"A server the list does not name on that port is trusted for the connection only",
		arguments: [nil, 6690] as [UInt16?]
	)
	func unlistedServerIsNotRemembered(listedPort: UInt16?) async throws {
		let result = try await ask(continuing: true, listedPort: listedPort)

		#expect(result.trusted)
		#expect(result.retentions == [.connectionOnly])
		#expect(result.fingerprint == nil)
	}
}
