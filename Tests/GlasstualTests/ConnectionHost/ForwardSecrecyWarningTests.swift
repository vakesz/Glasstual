// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Security
import Testing

/** A connection with no forward secrecy says so in the server console, every
 time.

 Keyed on the suite that was negotiated rather than on whether the fallback ran,
 so no path to a legacy suite can reach the console without the warning. */
@MainActor
@Suite("Forward-secrecy warning")
struct ForwardSecrecyWarningTests {
	private static func printedBodies(after suite: UInt16) throws -> [String] {
		let session = TestServerSession()
		let cipherSuite = try #require(tls_ciphersuite_t(rawValue: suite))

		session.connectionDidSecure(protocolType: .TLSv12, cipherSuite: cipherSuite)

		return (session.printedLines as NSArray).compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
	}

	private static let warning = String(localized: .IRC.connectionIsNotForwardSecret)

	@Test("A legacy suite warns that the connection is not forward secret")
	func legacySuiteWarns() throws {
		let bodies = try Self.printedBodies(after: 0x009C) // TLS_RSA_WITH_AES_128_GCM_SHA256

		#expect(bodies.contains(Self.warning))
		#expect(bodies.count == 2, "\(bodies)")
	}

	@Test("A forward-secret suite says nothing extra")
	func forwardSecretSuiteDoesNotWarn() throws {
		let bodies = try Self.printedBodies(after: 0xC030) // TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384

		#expect(bodies.contains(Self.warning) == false)
		#expect(bodies.count == 1, "\(bodies)")
	}
}
