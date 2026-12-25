// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
import Security

/// Why an ECDSA-NIST256P-CHALLENGE exchange or key import failed.
nonisolated enum ECDSAChallengeError: Error, Equatable, Sendable {
	/// The server's challenge is not valid base64.
	case challengeNotBase64
	/// The decoded challenge is not ``ECDSAChallengeClient/challengeLength`` bytes.
	case challengeLength(Int)
	/// The key could not produce a signature.
	case signingFailed
	/// The data is not a P-256 private key in a supported encoding.
	case unsupportedKey
	/// The data is larger than any supported key encoding.
	case keyDataTooLarge
}

/** Client side of SASL `ECDSA-NIST256P-CHALLENGE`.

 The exchange is three messages. After the server's empty `+` the client sends
 the account name; the server answers with a 32-byte challenge; the client
 answers with an ECDSA signature over it. The object holds no state of its own:
 the session decides which message is due and calls the matching method.

 The challenge is signed as the digest itself. Atheme and the other servers
 built on libecdsaauth pass the 32 challenge bytes to `ECDSA_verify` as an
 already-computed hash, so hashing them again with SHA-256 produces a signature
 those servers reject. The signature goes out DER-encoded, which is what
 `ecdsatool sign` prints and the servers decode. */
public nonisolated struct ECDSAChallengeClient: Sendable {
	/// The length of the challenge the mechanism defines, which is also the
	/// size of the digest a P-256 signature covers.
	static let challengeLength = 32

	public let privateKey: P256.Signing.PrivateKey
	/// The account the exchange names, sent as the authorization identity.
	public let authorizationIdentity: String

	public nonisolated init(privateKey: P256.Signing.PrivateKey, authorizationIdentity: String) {
		self.privateKey = privateKey
		self.authorizationIdentity = authorizationIdentity
	}

	/// The first response: the account name. An empty name is sent as `+`.
	public var identityPayload: Data {
		Data(authorizationIdentity.utf8)
	}

	/// The DER signature over the base64 challenge the server sent.
	public func response(forEncodedChallenge encoded: String) throws -> Data {
		guard let challenge = Data(base64Encoded: encoded) else {
			throw ECDSAChallengeError.challengeNotBase64
		}

		return try signature(forChallenge: challenge)
	}

	/// The DER-encoded signature over `challenge`, which must be exactly
	/// ``challengeLength`` bytes.
	func signature(forChallenge challenge: Data) throws -> Data {
		guard challenge.count == Self.challengeLength else {
			throw ECDSAChallengeError.challengeLength(challenge.count)
		}

		let attributes: [CFString: Any] = [
			kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
			kSecAttrKeyClass: kSecAttrKeyClassPrivate,
			kSecAttrKeySizeInBits: 256,
		]
		var failure: Unmanaged<CFError>?

		guard let secKey = SecKeyCreateWithData(
			privateKey.x963Representation as CFData,
			attributes as CFDictionary,
			&failure
		) else {
			failure?.release()
			throw ECDSAChallengeError.signingFailed
		}
		/* The digest algorithm signs the bytes as they are, without hashing, and
		 answers with an X9.62 (DER) signature. */
		guard let signature = SecKeyCreateSignature(
			secKey,
			.ecdsaSignatureDigestX962SHA256,
			challenge as CFData,
			&failure
		) else {
			failure?.release()
			throw ECDSAChallengeError.signingFailed
		}

		return signature as Data
	}
}
