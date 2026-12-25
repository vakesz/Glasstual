// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
@testable import Glasstual
import Testing

@Suite("DCC certificate fingerprint")
struct DCCCertificateFingerprintTests {
	@Test("The fingerprint is the SHA-256 of the DER")
	func digest() {
		let der = Data("certificate".utf8)
		#expect(DCCCertificateFingerprint(certificate: der).bytes == Data(SHA256.hash(data: der)))
	}

	@Test("Formatting is uppercase colon-separated octets in four lines of eight")
	func formatting() throws {
		let stored = try PropertyListEncoder().encode([Data((0 ..< 32).map { UInt8($0) })])
		let fingerprint = try #require(
			PropertyListDecoder().decode([DCCCertificateFingerprint].self, from: stored).first
		)
		let lines = [
			"00:01:02:03:04:05:06:07",
			"08:09:0A:0B:0C:0D:0E:0F",
			"10:11:12:13:14:15:16:17",
			"18:19:1A:1B:1C:1D:1E:1F",
		]
		#expect(fingerprint.grouped == lines)
		#expect(fingerprint.formatted == lines.joined(separator: ":"))
	}

	@Test("Coding round-trips and refuses a digest of the wrong length")
	func coding() throws {
		let fingerprint = DCCCertificateFingerprint(certificate: Data("x".utf8))
		let encoded = try PropertyListEncoder().encode([fingerprint])
		#expect(try PropertyListDecoder().decode([DCCCertificateFingerprint].self, from: encoded) == [fingerprint])

		let short = try PropertyListEncoder().encode([Data([1, 2, 3])])
		#expect(throws: DecodingError.self) {
			try PropertyListDecoder().decode([DCCCertificateFingerprint].self, from: short)
		}
	}
}
