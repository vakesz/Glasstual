// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CommonCrypto
import CryptoKit
import Foundation

/// The hash a SCRAM mechanism is built on. RFC 5802 is the construction;
/// RFC 7677 names SHA-256 and draft-melnikov-scram-sha-512 names SHA-512.
public nonisolated enum SCRAMHash: Sendable, CaseIterable {
	case sha256
	case sha512

	var mechanism: SASLMechanism {
		switch self {
		case .sha256: .scramSHA256
		case .sha512: .scramSHA512
		}
	}

	public init?(mechanism: SASLMechanism) {
		switch mechanism {
		case .scramSHA256: self = .sha256
		case .scramSHA512: self = .sha512
		default: return nil
		}
	}

	/// The digest length, which is also the length of the salted password.
	var keyLength: Int {
		switch self {
		case .sha256: Int(CC_SHA256_DIGEST_LENGTH)
		case .sha512: Int(CC_SHA512_DIGEST_LENGTH)
		}
	}

	var pbkdf2Algorithm: CCPseudoRandomAlgorithm {
		switch self {
		case .sha256: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256)
		case .sha512: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512)
		}
	}

	func hmac(key: Data, message: Data) -> Data {
		let key = SymmetricKey(data: key)
		switch self {
		case .sha256: return Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
		case .sha512: return Data(HMAC<SHA512>.authenticationCode(for: message, using: key))
		}
	}

	func hash(_ data: Data) -> Data {
		switch self {
		case .sha256: Data(SHA256.hash(data: data))
		case .sha512: Data(SHA512.hash(data: data))
		}
	}
}
