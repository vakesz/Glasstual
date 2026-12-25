// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("SASLprep")
struct SASLprepTests {
	@Test("The examples of RFC 4013 and a non-ASCII space prepare as specified", arguments: [
		("I\u{AD}X", "IX"),
		("user", "user"),
		("USER", "USER"),
		("\u{AA}", "a"),
		("\u{2168}", "IX"),
		("a\u{A0}b\u{3000}c", "a b c"),
	])
	func preparation(_ password: String, _ expected: String) {
		#expect(Array(SASLprep.prepared(password).unicodeScalars) == Array(expected.unicodeScalars))
	}

	@Test("A decomposed letter and its composed form prepare to the same code points")
	func normalisation() {
		#expect(Array(SASLprep.prepared("e\u{301}").unicodeScalars) == ["\u{E9}"])
		#expect(Array(SASLprep.prepared("\u{E9}").unicodeScalars) == ["\u{E9}"])
	}
}
