// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Testing

/** Which failures the transport answers by dialling again with the legacy
 suites added, and which it must not.

 The retry is a downgrade the server asked for, so the set of failures that
 reaches it is the whole of the security argument: a peer that can force a
 handshake failure may cost the connection its forward secrecy — which the
 console then says — and must not be able to cost it anything else. */
@Suite("Legacy cipher-suite fallback predicate")
nonisolated struct LegacyCipherSuiteFallbackTests {
	private static func retries(
		after code: Int?,
		alreadyOffered: Bool = false,
		certificateSeen: Bool = false
	) -> Bool {
		SecureTransportSupport.retriesWithLegacyCipherSuites(
			afterErrorCode: code,
			legacySuitesAlreadyOffered: alreadyOffered,
			peerCertificateSeen: certificateSeen
		)
	}

	@Test("A peer that accepted none of the offered suites is retried")
	func noSharedSuiteIsRetried() {
		/* -9824 errSSLPeerHandshakeFail is what a server that shares no suite
		 answers a modern offer with; -9801 errSSLNegotiation is the local shape
		 of the same disagreement. */
		#expect(Self.retries(after: -9824))
		#expect(Self.retries(after: -9801))
		#expect(SecureTransportSupport.namesNoSharedCipherSuite(errorCode: -9824))
		#expect(SecureTransportSupport.namesNoSharedCipherSuite(errorCode: -9801))
	}

	@Test(
		"A failure a cipher suite cannot fix is never retried",
		arguments: [
			-9800, // errSSLProtocol
			-9802, // errSSLFatalAlert
			-9807, // errSSLXCertChainInvalid
			-9808, // errSSLBadCert
			-9812, // errSSLCertExpired
			-9813, // errSSLCertNotYetValid
			-9814, // errSSLUnknownRootCert
			-9815, // errSSLNoRootCert
			-9816, // errSSLClosedNoNotify — a throttled reconnect
			-9819, // errSSLPeerUnexpectedMsg
			-9843, // errSSLHostNameMismatch
			-9999, // what an out-of-range code normalises to
		]
	)
	func otherFailuresAreNotRetried(code: Int) {
		#expect(Self.retries(after: code) == false)
		#expect(SecureTransportSupport.namesNoSharedCipherSuite(errorCode: code) == false)
	}

	/// A timeout, a cancel and a POSIX or DNS failure reach the decision with no
	/// TLS code at all.
	@Test("A failure that is not a TLS failure is never retried")
	func nonTLSFailuresAreNotRetried() {
		#expect(Self.retries(after: nil) == false)
	}

	@Test("The legacy suites are offered once and once only")
	func theRetryHappensOnlyOnce() {
		#expect(Self.retries(after: -9824, alreadyOffered: false))
		#expect(Self.retries(after: -9824, alreadyOffered: true) == false)
	}

	/** A suite both sides agreed on is named in the server's first message, so a
	 handshake that got as far as the peer's certificate agreed on one. A
	 certificate failure reported as -9824 therefore stops the retry on this
	 condition even before the code is looked at. */
	@Test("A failure after the peer's certificate is never retried")
	func failuresAfterTheCertificateAreNotRetried() {
		#expect(Self.retries(after: -9824, certificateSeen: true) == false)
		#expect(Self.retries(after: -9801, certificateSeen: true) == false)
	}
}
