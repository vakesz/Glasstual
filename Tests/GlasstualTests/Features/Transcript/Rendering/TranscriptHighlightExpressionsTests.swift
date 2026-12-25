// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// A keyword in Regular Expression mode used to be compiled once per keyword
/// per rendered line, failures included.
@Suite("Transcript highlight expressions")
struct TranscriptHighlightExpressionsTests {
	@Test("A pattern is compiled once and answered from the cache afterwards")
	func compiledPatternsAreReused() {
		let cache = TranscriptHighlightExpressions()
		let first = cache.expression(for: "gl[a]sstual")
		let second = cache.expression(for: "gl[a]sstual")
		#expect(first != nil)
		#expect(first === second)
	}
}
