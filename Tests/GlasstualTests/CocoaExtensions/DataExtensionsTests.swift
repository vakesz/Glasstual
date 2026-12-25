// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CryptoKit
import Foundation
import Testing

@Suite("Data digests")
@MainActor
struct DataExtensionsTests {
	@Test("Digests render as lowercase hex of the published length")
	func digestsRenderAsHex() {
		let source = Data("abc".utf8) as NSData

		#expect(source.sha1Hex == "a9993e364706816aba3e25717850c26c9cd0d89d")
		#expect(source.sha256Hex == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
		#expect(source.sha512Hex == "ddaf35a193617abacc417349ae204131" +
			"12e6fa4e89a97ea20a9eeee64b55d39a" +
			"2192992a274fc1a836ba3c23a3feebbd" +
			"454d4423643ce80e2a9ac94fa54ca49f")
	}
}
