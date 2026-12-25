// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation

/** The P-256 key SASL ECDSA signs with: how it is stored, shown and imported.

 The keychain item holds the base64 of the 32-byte raw representation. */
public nonisolated enum ECDSASigningKey {
	/// The largest key file import reads. A PEM-encoded P-256 key is a few
	/// hundred bytes; anything past this is not one.
	public static let maximumImportLength = 16384

	/// The length of a P-256 private scalar.
	private static let scalarLength = 32

	public static func generate() -> P256.Signing.PrivateKey {
		P256.Signing.PrivateKey()
	}

	/// The string the keychain item holds for `key`.
	public static func storedRepresentation(of key: P256.Signing.PrivateKey) -> String {
		key.rawRepresentation.base64EncodedString()
	}

	/// The key a keychain item's string holds, or nil when it is not one.
	public static func privateKey(fromStored stored: String) -> P256.Signing.PrivateKey? {
		guard let raw = Data(base64Encoded: stored) else { return nil }
		return try? P256.Signing.PrivateKey(rawRepresentation: raw)
	}

	/** The public key as registration commands expect it: the base64 of the
	 33-byte compressed point. Atheme's `NickServ SET PUBKEY` takes this form,
	 and so does the output of `ecdsatool keygen`. */
	public static func registrationPublicKey(of key: P256.Signing.PrivateKey) -> String {
		key.publicKey.compressedRepresentation.base64EncodedString()
	}

	/** A key from the contents of a file.

	 Accepts PEM text holding a PKCS #8 (`PRIVATE KEY`) or SEC1
	 (`EC PRIVATE KEY`, what `openssl ecparam -genkey` and `ecdsatool` write)
	 block, in which case other blocks such as `EC PARAMETERS` are skipped;
	 binary PKCS #8 DER; or the bare 32-byte scalar. */
	public static func privateKey(importing data: Data) throws -> P256.Signing.PrivateKey {
		guard data.count <= maximumImportLength else {
			throw ECDSAChallengeError.keyDataTooLarge
		}

		if let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN") {
			guard let block = privateKeyBlock(in: text),
			      let key = try? P256.Signing.PrivateKey(pemRepresentation: block)
			else {
				throw ECDSAChallengeError.unsupportedKey
			}

			return key
		}

		if let key = try? P256.Signing.PrivateKey(derRepresentation: data) {
			return key
		}
		if data.count == scalarLength, let key = try? P256.Signing.PrivateKey(rawRepresentation: data) {
			return key
		}

		throw ECDSAChallengeError.unsupportedKey
	}

	private static func privateKeyBlock(in text: String) -> String? {
		for label in ["PRIVATE KEY", "EC PRIVATE KEY"] {
			let begin = "-----BEGIN \(label)-----"
			let end = "-----END \(label)-----"

			if let start = text.range(of: begin), let finish = text.range(of: end, range: start.upperBound ..< text.endIndex) {
				return String(text[start.lowerBound ..< finish.upperBound])
			}
		}

		return nil
	}
}
