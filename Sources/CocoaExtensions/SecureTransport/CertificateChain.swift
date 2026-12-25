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

public extension SecureTransportSupport {
	static func trust(fromCertificateChain chain: [Data], policyName: String) -> SecTrust? {
		let certificates = chain.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
		guard certificates.isEmpty == false else { return nil }
		let policy = SecPolicyCreateSSL(true, policyName as CFString)
		var trust: SecTrust?
		guard SecTrustCreateWithCertificates(certificates as CFArray, policy, &trust) == errSecSuccess,
		      let result = trust
		else { return nil }
		// Trust evaluation happens on the calling queue; never hit the network
		// for OCSP/AIA from there.
		_ = SecTrustSetNetworkFetchAllowed(result, false)
		return result
	}

	static func certificates(in trust: SecTrust) -> [Data]? {
		guard let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate] else { return nil }
		return certificates.map { SecCertificateCopyData($0) as Data }
	}

	/// Builds the client chain from supplied certificates and local keychains.
	/// This prepares the identity for presentation; the peer decides whether it
	/// trusts it. Self-signed IRC identities do not need a locally trusted root.
	static func localIdentity(
		_ identity: SecIdentity,
		certificateChain: [SecCertificate] = []
	) throws -> sec_identity_t {
		var certificate: SecCertificate?
		let certificateStatus = SecIdentityCopyCertificate(identity, &certificate)
		guard certificateStatus == errSecSuccess, let certificate else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(certificateStatus == errSecSuccess ? errSecDecode : certificateStatus))
		}

		var trust: SecTrust?
		let trustStatus = SecTrustCreateWithCertificates(
			([certificate] + certificateChain) as CFArray, SecPolicyCreateBasicX509(), &trust
		)
		guard trustStatus == errSecSuccess, let trust else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(trustStatus == errSecSuccess ? errSecDecode : trustStatus))
		}
		let fetchStatus = SecTrustSetNetworkFetchAllowed(trust, false)
		guard fetchStatus == errSecSuccess else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(fetchStatus))
		}
		_ = SecTrustEvaluateWithError(trust, nil)
		guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], !chain.isEmpty else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecCreateChainFailed))
		}

		// Network.framework already sends the leaf from SecIdentity. Its extra
		// certificate array must start with the issuer, never repeat the leaf.
		guard let result = sec_identity_create_with_certificates(identity, Array(chain.dropFirst()) as CFArray) else {
			throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInternalComponent))
		}
		return result
	}
}
