// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
@testable import Glasstual
import Testing

/** What stands behind a TLS connection's certificate decides whether the account
 password may be sent over it and whether an STS policy may be stored, so the
 three answers have to stay apart. */
@MainActor
@Suite("Connection certificate assurance", .timeLimit(.minutes(1)))
struct ConnectionCertificateAssuranceTests {
	private func connection(reporting assurance: PeerCertificateAssurance?) async throws -> Connection {
		let session = TestServerSession()
		session.setConnectionTransportForTesting(.connected)
		let connection = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = connection
		if let assurance {
			connection.callbackReceiver.didSecureConnection(
				withProtocolType: .TLSv12,
				cipherSuite: tlsCipherSuiteUnknown,
				leafCertificate: nil,
				assurance: assurance
			)
			try await Eventually.until("TLS to come up") { connection.isSecured }
		}
		return connection
	}

	@Test("A connection without TLS has no assurance")
	func plainConnectionHasNone() async throws {
		let connection = try await connection(reporting: nil)

		#expect(connection.certificateAssurance == nil)
		#expect(connection.isSecuredWithValidatedCertificate == false)
	}

	@Test(
		"The host's word is kept, and only a chain the system accepted counts as validated",
		arguments: [PeerCertificateAssurance.validated, .acceptedByUser, .unverified]
	)
	func reportedAssuranceIsKept(assurance: PeerCertificateAssurance) async throws {
		let connection = try await connection(reporting: assurance)

		#expect(connection.certificateAssurance == assurance)
		#expect(connection.isSecuredWithValidatedCertificate == (assurance == .validated))
	}
}
