// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Network
import Security
import Testing

/** A TLS listener on loopback presenting a self-signed certificate.

 A self-signed chain exercises the async certificate validator: the system will
 not trust it, the failure is recoverable, and the service asks the application. */
private actor LoopbackTLSServer {
	private let parameters: NWParameters
	private var listener: LoopbackListener?
	private var peer: NWConnection?
	private var readyPeer: NWConnection?
	private var received = Data()
	private let arrivals = ArrivalGate()

	init(protocolVersion: tls_protocol_version_t? = nil) throws {
		let options = NWProtocolTLS.Options()

		try sec_protocol_options_set_local_identity(options.securityProtocolOptions, LoopbackNetwork.loopbackIdentity())
		if let protocolVersion {
			sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, protocolVersion)
			sec_protocol_options_set_max_tls_protocol_version(options.securityProtocolOptions, protocolVersion)
		}

		parameters = NWParameters(tls: options)
	}

	/// The port the listener settled on, once it is ready.
	func start() async throws -> UInt16 {
		let listener = try await LoopbackListener.start(using: parameters) { [weak self] connection in
			Task { await self?.accept(connection) }
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		peer.map(LoopbackNetwork.close)
		peer = nil
		listener?.stop()
	}

	/// Sends one IRC line after the session accepts the certificate and waits for
	/// the transport to report it written.
	func send(_ line: String) async throws {
		try await LoopbackNetwork.send(Data((line + "\r\n").utf8), on: readyPeerConnection())
	}

	private func accept(_ connection: NWConnection) {
		peer = connection
		connection.stateUpdateHandler = { [weak self] state in
			guard case .ready = state else { return }
			Task { await self?.peerBecameReady(connection) }
		}

		connection.start(queue: .global())
		receiveNextChunk()
	}

	private func peerBecameReady(_ connection: NWConnection) {
		readyPeer = connection
		arrivals.signal()
	}

	private func receiveNextChunk() {
		peer?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
			Task { await self?.received(data, complete: complete || error != nil) }
		}
	}

	private func received(_ data: Data?, complete: Bool) {
		if let data {
			received.append(data)
			arrivals.signal()
		}
		if complete == false {
			receiveNextChunk()
		}
	}

	func registrationLines() async throws -> [String] {
		try await arrivals.wait(for: "the registration lines") {
			let lines = (String(bytes: received, encoding: .utf8) ?? "").components(separatedBy: "\r\n")
			return lines.count >= 4 ? Array(lines.dropLast()) : nil
		}
	}

	func serverName() async throws -> String? {
		let peer = try await readyPeerConnection()
		guard let metadata = peer.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
		      let name = sec_protocol_metadata_copy_server_name(metadata.securityProtocolMetadata)
		else { return nil }
		defer { free(UnsafeMutableRawPointer(mutating: name)) }
		return String(cString: name)
	}

	private func readyPeerConnection() async throws -> NWConnection {
		try await arrivals.wait(for: "the client's TLS handshake") { readyPeer }
	}
}

/** Async certificate validation, driven end to end through the real XPC
 service, a real TLS handshake, and a certificate the system refuses.

 The handshake remains suspended without blocking a thread while the person
 answers. "No" delivers zero bytes and closes; "yes" completes the handshake
 and delivers everything in order. */
@Suite("Async certificate validation over loopback TLS", .serialized)
nonisolated struct AsyncCertificateValidationLoopbackTests {
	private static let testLines = [
		":loopback 001 tester :first",
		":loopback 002 tester :second",
		":loopback 003 tester :third",
	]

	private static let registration = ["CAP LS 302", "NICK tester", "USER tester 0 * :Tester"]

	@Test("A rejected certificate delivers no bytes and closes the connection")
	@concurrent
	func rejectedTrustDeliversNothing() async throws {
		let outcome = try await Self.driveHandshake(answering: .reject)

		#expect(outcome.received.isEmpty, "the peer's bytes reached the application after the user said no")
		#expect(outcome.secured == nil)
		try Self.expectBadCertificate(outcome)
	}

	@Test("An accepted certificate completes the handshake and delivers bytes in order")
	@concurrent
	func acceptedTrustDeliversBytesInOrder() async throws {
		let outcome = try await Self.driveHandshake(answering: .accept)

		#expect(outcome.received == Self.testLines, "the bytes did not arrive, or did not arrive in order")
		#expect(outcome.connectedBeforeTrust == false)
	}

	/// Consent to send a password over an unchecked chain is bound to this
	/// certificate, so the application has to be told which one it was.
	@Test("The secured report carries the certificate the server presented")
	@concurrent
	func securedReportCarriesTheLeafCertificate() async throws {
		let outcome = try await Self.driveHandshake(answering: .accept)

		let secured = try #require(outcome.secured, "the connection never reported itself secured")
		let leaf = try #require(secured.leafCertificate, "the secured report named no certificate")

		#expect(leaf == outcome.exported?.certificateChain.first)
		#expect(secured.assurance == .acceptedByUser)
	}

	@Test("The certificate the user accepted before connects without a prompt, and never counts as validated")
	@concurrent
	func acceptedCertificateIsNotAskedAboutAgain() async throws {
		let accepted = try Self.serverCertificateFingerprint()
		/* The answer would refuse, so a prompt would end the connection. */
		let outcome = try await Self.driveHandshake(answering: .reject) { config in
			config.acceptedCertificateFingerprint = accepted
		}

		#expect(outcome.exported == nil, "the application was asked")
		#expect(outcome.secured?.assurance == .acceptedByUser)
		#expect(outcome.received == Self.testLines)
	}

	@Test("Any other certificate is put to the user, whatever was accepted before")
	@concurrent
	func anotherCertificateIsAskedAbout() async throws {
		var other = try Self.serverCertificateFingerprint()
		other[other.startIndex] ^= 1
		let outcome = try await Self.driveHandshake(answering: .reject) { config in
			config.acceptedCertificateFingerprint = other
		}

		#expect(outcome.exported != nil, "the application was not asked")
		#expect(outcome.secured == nil)
		#expect(outcome.received.isEmpty)
		try Self.expectBadCertificate(outcome)
	}

	@Test("A connection set not to check the chain reports the certificate as unverified")
	@concurrent
	func uncheckedChainIsUnverified() async throws {
		let outcome = try await Self.driveHandshake(answering: .reject) { config in
			config.connectionShouldValidateCertificateChain = false
		}

		#expect(outcome.exported == nil)
		#expect(outcome.secured?.assurance == .unverified)
	}

	@Test("TLS 1.2 and 1.3 both report the negotiated version", arguments: [tls_protocol_version_t.TLSv12, .TLSv13])
	@concurrent
	func supportedProtocolVersions(protocolVersion: tls_protocol_version_t) async throws {
		let outcome = try await Self.driveHandshake(answering: .accept, serverProtocolVersion: protocolVersion)
		#expect(outcome.secured?.protocolVersion == protocolVersion)
		#expect(outcome.registration == Self.registration)
	}

	@Test("The endpoint supplies the TLS server name and certificate policy host", arguments: ["localhost", "127.0.0.1"])
	@concurrent
	func endpointPreservesServerIdentity(serverAddress: String) async throws {
		let outcome = try await Self.driveHandshake(answering: .accept, serverAddress: serverAddress)
		// An address is never sent as a TLS server name.
		#expect(outcome.serverName == (serverAddress == "localhost" ? serverAddress : nil))
		#expect(outcome.exported?.serverName == serverAddress)
		#expect(outcome.secured != nil)
	}

	@Test("Closing while the certificate prompt is unanswered cancels the handshake")
	@concurrent
	func closeCancelsPendingTrust() async throws {
		let outcome = try await Self.driveHandshake(answering: .closeInstead)
		#expect(outcome.exported?.certificateChain.isEmpty == false)
		#expect(outcome.disconnected)
		#expect(outcome.received.isEmpty)
		#expect(outcome.secured == nil)
		#expect(outcome.connectedBeforeTrust == false)
	}

	@Test("STS refuses an untrusted certificate, even one accepted before, without offering an override", arguments: [false, true])
	@concurrent
	func strictTrustCannotBeOverridden(validatesCertificateChain: Bool) async throws {
		let accepted = try Self.serverCertificateFingerprint()
		let outcome = try await Self.driveHandshake(answering: .accept) { config in
			config.acceptedCertificateFingerprint = accepted
			config.connectionRequiresTrustedCertificate = true
			config.connectionShouldValidateCertificateChain = validatesCertificateChain
		}
		#expect(outcome.exported == nil)
		#expect(outcome.received.isEmpty)
		#expect(outcome.secured == nil)
		try Self.expectBadCertificate(outcome)
	}

	@Test("A missing configured client identity fails instead of connecting anonymously")
	@concurrent
	func missingClientIdentityFailsClosed() async throws {
		let outcome = try await Self.driveHandshake(answering: .accept) { config in
			config.identityClientSideCertificate = Data([0, 1, 2])
		}
		#expect(outcome.disconnected)
		#expect(outcome.disconnectError != nil)
		#expect(outcome.exported == nil)
		#expect(outcome.secured == nil)
		#expect(outcome.registration.isEmpty)
	}

	// MARK: - The harness

	private enum Answer {
		case accept, reject, closeInstead
	}

	private struct Outcome {
		var received: [String] = []
		var secured: ConnectionHostEvent.Security?
		/// What the host exported for the prompt, or `nil` when it never asked.
		var exported: SecureConnectionInformation?
		var connectedBeforeTrust = false
		var registration: [String] = []
		var disconnected = false
		var disconnectError: NSError?
		var serverName: String?
	}

	/// The fingerprint of the certificate the listener presents.
	private static func serverCertificateFingerprint() throws -> Data {
		var certificate: SecCertificate?
		let status = try SecIdentityCopyCertificate(LoopbackNetwork.identity(named: "LoopbackTestIdentity"), &certificate)
		try #require(status == errSecSuccess)

		return try ServerTrustEvaluation.fingerprint(ofCertificate: SecCertificateCopyData(#require(certificate)) as Data)
	}

	private static func expectBadCertificate(_ outcome: Outcome) throws {
		let error = try #require(outcome.disconnectError, "the connection was not closed")
		#expect(error.domain == connectionErrorDomain)
		#expect(error.code == Int(ConnectionErrorCode.badCertificate.rawValue))
	}

	/** Connects the real service to the loopback listener, answers the trust
	 prompt, registers, sends ``testLines`` after an accepted handshake, and
	 collects what the application was told. */
	private static func driveHandshake(
		answering answer: Answer,
		serverProtocolVersion: tls_protocol_version_t? = nil,
		serverAddress: String = "127.0.0.1",
		configure: (inout ConnectionConfig) -> Void = { _ in }
	) async throws -> Outcome {
		let server = try LoopbackTLSServer(protocolVersion: serverProtocolVersion)
		let port = try await server.start()
		defer { Task { await server.stop() } }

		var config = ConnectionHostHarness.config(port: port, secure: true, address: serverAddress)
		configure(&config)

		return try await ConnectionHostHarness.run(config) { harness in
			var outcome = Outcome()

			while outcome.received.count < testLines.count, let event = await harness.next() {
				switch event {
				case let .requestTrust(decide):
					outcome.exported = try await harness.exportedTrust()
					switch answer {
					case .accept: decide(true)
					case .reject: decide(false)
					case .closeInstead: harness.host.close()
					}
				case .didConnect:
					outcome.connectedBeforeTrust = outcome.exported == nil
					registration.forEach { harness.send($0) }
					for line in testLines {
						try await server.send(line)
					}
				case let .didSecure(security):
					outcome.secured = security
				case let .didReceive(batch):
					outcome.received += ConnectionHostHarness.strings(batch)
				case let .didDisconnect(error):
					outcome.disconnected = true
					outcome.disconnectError = error as NSError?
					return outcome
				default:
					break
				}
			}

			outcome.registration = try await server.registrationLines()
			outcome.serverName = try await server.serverName()
			return outcome
		}
	}
}
