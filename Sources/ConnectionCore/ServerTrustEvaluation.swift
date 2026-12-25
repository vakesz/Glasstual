// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
import Security

/** What the system makes of a server's certificate chain, judged for the
 address the connection was asked to reach.

 The policy is set here rather than taken from the trust object as it arrives:
 a chain that is good for some other name must never pass, whatever policy the
 caller's TLS stack attached. */
public nonisolated struct ServerTrustEvaluation: Sendable {
	public struct Failure: Sendable {
		/// The system's sentence for it, when it has one.
		public let description: String?
		/// The `OSStatus` the evaluation ended with.
		public let code: Int
		/// Whether the system leaves the decision to the user. A revoked or
		/// malformed certificate is refused outright.
		public let isRecoverable: Bool
	}

	/// The DER-encoded chain, leaf first.
	public let certificateChain: [Data]

	/// Why the system did not trust the chain, or nil when it did.
	public let failure: Failure?

	/** Evaluates `trust` as a server certificate for `serverAddress`.

	 Blocks the calling thread while the system builds the chain, so it is
	 called off the main thread. */
	public static func evaluate(_ trust: SecTrust, serverAddress: String) -> ServerTrustEvaluation {
		let policy = SecPolicyCreateSSL(true, policyName(forServerAddress: serverAddress) as CFString)
		let policyStatus = SecTrustSetPolicies(trust, policy)

		/* Without the policy the evaluation would answer some other question. */
		guard policyStatus == errSecSuccess else {
			return ServerTrustEvaluation(
				certificateChain: SecureTransportSupport.certificates(in: trust) ?? [],
				failure: Failure(
					description: SecCopyErrorMessageString(policyStatus, nil) as String?,
					code: Int(policyStatus),
					isRecoverable: false
				)
			)
		}

		var evaluationError: CFError?
		let trusted = SecTrustEvaluateWithError(trust, &evaluationError)
		var result = SecTrustResultType.invalid
		SecTrustGetTrustResult(trust, &result)

		return ServerTrustEvaluation(
			certificateChain: SecureTransportSupport.certificates(in: trust) ?? [],
			failure: trusted ? nil : Failure(
				description: (evaluationError as Error?)?.localizedDescription,
				code: evaluationError.map(CFErrorGetCode) ?? Int(errSecNotTrusted),
				isRecoverable: result == .recoverableTrustFailure
			)
		)
	}

	/** `serverAddress` as a certificate policy names it.

	 An IPv6 address loses its brackets and its zone: neither can appear in a
	 certificate, and a policy holding either matches none. */
	public static func policyName(forServerAddress serverAddress: String) -> String {
		var address = serverAddress[...]
		if address.first == "[", address.last == "]" {
			address = address.dropFirst().dropLast()
		}
		guard address.contains(":") else { return String(address) }

		return String(address.prefix { $0 != "%" })
	}

	/// The SHA-256 of a DER-encoded certificate, which is how an accepted one is
	/// remembered and recognized.
	public static func fingerprint(ofCertificate certificate: Data) -> Data {
		Data(SHA256.hash(data: certificate))
	}
}
