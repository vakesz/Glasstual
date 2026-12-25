// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network
import Security
import Testing

/** A certificate has to be for the server that was dialled, whatever policy the
 TLS stack attached to the chain.

 Each test trusts exactly the certificate the listener presents, so the name is
 all that is left to refuse. */
@Suite("Server trust evaluation", .serialized, .timeLimit(.minutes(1)))
nonisolated struct ServerTrustEvaluationTests {
	/// For `localhost` and `127.0.0.1`.
	private static let matching = "NameMatchTestIdentity"
	/// For `other.glasstual.test` and `192.0.2.1`.
	private static let mismatching = "NameMismatchTestIdentity"

	/// 15 January 2027, inside the validity of both fixtures.
	private static let verificationDate = Date(timeIntervalSince1970: 1_800_000_000)

	/// How the certificate validator gets the trust object: as the TLS stack
	/// made it, or with a policy that names no server.
	enum AttachedPolicy: Sendable {
		case fromTLSStack, nameless
	}

	@Test("A trusted certificate for the dialled name or address is accepted", arguments: ["localhost", "127.0.0.1"])
	@concurrent
	func certificateForTheServerIsAccepted(address: String) async throws {
		let evaluation = try await Self.evaluate(presenting: Self.matching, dialling: address)

		#expect(evaluation.failure == nil, "\(String(describing: evaluation.failure))")
		#expect(evaluation.certificateChain.count == 1)
	}

	@Test("A trusted certificate for another name is refused", arguments: ["localhost", "127.0.0.1"])
	@concurrent
	func certificateForAnotherServerIsRefused(address: String) async throws {
		let evaluation = try await Self.evaluate(presenting: Self.mismatching, dialling: address)

		#expect(evaluation.failure?.code == Int(errSecHostNameMismatch))
	}

	@Test("An address the certificate does not list is refused")
	@concurrent
	func unlistedAddressIsRefused() async throws {
		let evaluation = try await Self.evaluate(presenting: Self.matching, dialling: "::1")

		#expect(evaluation.failure?.code == Int(errSecHostNameMismatch))
	}

	/// The one that fails when the evaluation leans on the policy it is handed.
	@Test("A trust object whose policy names no server is still checked for the dialled one")
	@concurrent
	func namelessPolicyIsReplaced() async throws {
		let refused = try await Self.evaluate(presenting: Self.mismatching, dialling: "localhost", attached: .nameless)
		let accepted = try await Self.evaluate(presenting: Self.matching, dialling: "localhost", attached: .nameless)

		#expect(refused.failure?.code == Int(errSecHostNameMismatch))
		#expect(accepted.failure == nil)
	}

	@Test(
		"An IPv6 address loses its brackets and zone; everything else is used as it is",
		arguments: [
			("[::1]", "::1"),
			("fe80::1%en0", "fe80::1"),
			("[fe80::1%en0]", "fe80::1"),
			("irc.example.net", "irc.example.net"),
			("192.0.2.1", "192.0.2.1"),
		]
	)
	func policyNames(address: String, name: String) {
		#expect(ServerTrustEvaluation.policyName(forServerAddress: address) == name)
	}

	// MARK: - The harness

	/// Dials a listener presenting `identity` at `address` and returns what the
	/// certificate validator made of the chain.
	private static func evaluate(
		presenting identity: String,
		dialling address: String,
		attached policy: AttachedPolicy = .fromTLSStack
	) async throws -> ServerTrustEvaluation {
		let options = NWProtocolTLS.Options()
		try sec_protocol_options_set_local_identity(
			options.securityProtocolOptions,
			#require(sec_identity_create(LoopbackNetwork.identity(named: identity)))
		)
		let listener = try await LoopbackListener.start(using: NWParameters(tls: options)) { $0.start(queue: .global()) }
		defer { listener.stop() }

		let anchor = try certificate(ofIdentity: identity)
		let (evaluations, evaluated) = AsyncStream<ServerTrustEvaluation>.makeStream()
		let endpoint = try NWEndpoint.hostPort(
			host: NWEndpoint.Host(address),
			port: #require(NWEndpoint.Port(rawValue: listener.port))
		)
		let parameters = NWParametersBuilder.parameters {
			TLS().certificateValidator { _, trust in
				let trust = sec_trust_copy_ref(trust).takeRetainedValue()
				guard prepare(trust, trusting: anchor, attached: policy) else { return false }
				evaluated.yield(ServerTrustEvaluation.evaluate(trust, serverAddress: address))
				/* The handshake has served its purpose either way. */
				return false
			}
		}

		/* A name with several addresses keeps the refused connection waiting for
		 another one, so the evaluation ends the attempt, not the connection. */
		let dialling = Task {
			defer { evaluated.finish() }
			try await withNetworkConnection(to: endpoint, using: parameters) { connection in
				try await connection.send(Data("unreachable".utf8))
			}
		}
		defer { dialling.cancel() }
		let evaluation = await evaluations.first { _ in true }

		return try #require(evaluation, "the certificate validator never ran")
	}

	private static func prepare(_ trust: SecTrust, trusting anchor: Data, attached policy: AttachedPolicy) -> Bool {
		guard let anchor = SecCertificateCreateWithData(nil, anchor as CFData),
		      SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
		      SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
		      SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
		      SecTrustSetVerifyDate(trust, verificationDate as CFDate) == errSecSuccess
		else { return false }

		return policy == .fromTLSStack || SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, nil)) == errSecSuccess
	}

	private static func certificate(ofIdentity name: String) throws -> Data {
		var certificate: SecCertificate?
		try #require(SecIdentityCopyCertificate(LoopbackNetwork.identity(named: name), &certificate) == errSecSuccess)

		return try SecCertificateCopyData(#require(certificate)) as Data
	}
}
