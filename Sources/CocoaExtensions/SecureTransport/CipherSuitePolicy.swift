/* *********************************************************************
 *
 *            Copyright (c) 2024 Codeux Software, LLC
 *     Please see ACKNOWLEDGEMENT for additional information.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 *
 *  * Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *  * Neither the name of "Codeux Software, LLC", nor the names of its
 *    contributors may be used to endorse or promote products derived
 *    from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 *********************************************************************** */

import Foundation
import Security

public let tlsProtocolVersionUnknown = tls_protocol_version_t(rawValue: 0)!
public let tlsCipherSuiteUnknown = tls_ciphersuite_t(rawValue: 0)!

/** Which cipher suites a handshake offers. The raw values are persisted with a
 server configuration.

 `.system` names no suite of its own: the handshake is handed the platform's
 default group, which is the list Apple keeps current. The two named lists only
 narrow that, and neither of them includes a suite without forward secrecy --
 those are reached by the transport's own fallback and by nothing a user can
 pick. */
public enum CipherSuiteCollection: UInt, Codable, Sendable {
	/// The operating system's default group.
	case system = 0

	/// TLS 1.3, then ECDHE with an AEAD, then ECDHE with CBC and SHA-2.
	case modern = 1

	/// `.modern`'s suites plus the SHA-1 ones an older server may be limited to.
	case intermediate = 2
}

public enum SecureTransportSupport {
	public static var minimumProtocolType: tls_protocol_version_t {
		.TLSv12
	}

	/// Whether `suite` has no forward secrecy, so that a later compromise of the
	/// server's key decrypts a recorded session.
	public static func isCipherSuiteLegacy(_ suite: tls_ciphersuite_t) -> Bool {
		nonForwardSecretSuites.contains(suite.rawValue)
	}

	/// The suites `collection` offers, most preferred first. `.system` offers
	/// none of its own: the handshake takes the platform's default group.
	public static func cipherSuites(inCollection collection: CipherSuiteCollection) -> [NSNumber] {
		let suites: [UInt16] = switch collection {
		case .system: []
		case .modern: modernSuites
		case .intermediate: intermediateSuites
		}

		return suites.map(NSNumber.init(value:))
	}

	/** What the transport's own fallback adds to whichever suites were selected,
	 once, when the peer refused every one of them.

	 Static RSA: the session key is encrypted to the server's long-term key, so a
	 recording of the session is readable by anyone who later obtains that key.
	 No selection offers these. A server that offers nothing else is reached
	 only once the user has agreed to it, and the connection says so every time. */
	public static let legacyCipherSuites: [NSNumber] = legacySuites.map(NSNumber.init(value:))

	public static func isTLSError(_ error: NSError) -> Bool {
		error.domain == "kCFStreamErrorDomainSSL"
	}

	/// Whether `code` says the two sides found no cipher suite in common.
	/// `errSSLPeerHandshakeFail` is the alert a server sends when it accepted
	/// none of the suites offered; `errSSLNegotiation` is the local shape of the
	/// same disagreement.
	public static func namesNoSharedCipherSuite(errorCode code: Int) -> Bool {
		noSharedCipherSuiteErrors.contains(code)
	}

	/** Whether a handshake that failed with `code` may be dialled again with
	 ``legacyCipherSuites`` added to what was offered.

	 Only a failure to agree on a suite qualifies. A certificate the client will
	 not accept, a protocol version no suite can change, a session the peer
	 dropped without a close-notify (-9816, the shape of a throttled reconnect),
	 a timeout and a cancel are all refused.

	 The other two conditions are what keeps the downgrade honest. It is offered
	 at most once per connection attempt, and only while the peer's certificate
	 has not been seen: the suite both sides agreed on is named in the server's
	 first message, so a failure that arrives after a certificate cannot be one
	 a suite would fix. A peer able to force a handshake failure therefore gains
	 nothing but a downgrade the negotiated suite reports back. */
	public static func retriesWithLegacyCipherSuites(
		afterErrorCode code: Int?,
		legacySuitesAlreadyOffered: Bool,
		peerCertificateSeen: Bool
	) -> Bool {
		guard let code, legacySuitesAlreadyOffered == false, peerCertificateSeen == false else {
			return false
		}

		return namesNoSharedCipherSuite(errorCode: code)
	}

	/* Every raw value below is a case of `tls_ciphersuite_t`. The enum is what
	 Network.framework negotiates from, so a value outside it is not a weaker
	 choice — it is silently no choice at all, and the list the user picked
	 stops being the list that is offered. `cipherSuiteRawValuesAreDefined`
	 pins that. */

	/** The TLS 1.3 suites, which every handshake offers.

	 `TLS.cipherSuites(_:)` narrows the TLS 1.2 suites only: Network.framework
	 adds these three to whatever list it is given. Both named lists carry them,
	 so what the user is shown is what is offered. */
	private static let tls13Suites: [UInt16] = [0x1302, 0x1301, 0x1303]

	private static let modernSuites: [UInt16] = tls13Suites + [
		0xC02C, 0xC030, 0xCCA9, 0xCCA8, 0xC02B, 0xC02F,
		0xC024, 0xC028, 0xC023, 0xC027,
	]

	/** The ECDHE suites, SHA-1 included, less the DHE and DHE-DSS suites the
	 platform does not implement. */
	private static let intermediateSuites: [UInt16] = tls13Suites + [
		0xC02F, 0xC02B, 0xC030, 0xC02C,
		0xC027, 0xC023, 0xC013, 0xC009, 0xC028, 0xC024, 0xC014, 0xC00A,
	]

	/// What ``legacyCipherSuites`` offers, most preferred first.
	private static let legacySuites: [UInt16] = [0x009C, 0x009D, 0x003C, 0x003D, 0x002F, 0x0035]

	/// Every suite with no forward secrecy, ``legacySuites`` plus the 3DES suite
	/// no list here offers but the platform's own group names.
	private static let nonForwardSecretSuites: Set<UInt16> = Set(legacySuites + [0x000A])

	/// The codes ``namesNoSharedCipherSuite(errorCode:)`` answers for:
	/// `errSSLPeerHandshakeFail` and `errSSLNegotiation`.
	private static let noSharedCipherSuiteErrors: Set<Int> = [-9824, -9801]
}
