// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
struct MessageTagLimitTests {
	/// IRCv3 caps the tag section at 8191 bytes.
	@Test
	func oversizedTagSectionsAreDropped() {
		let oversized = "a=" + String(repeating: "b", count: 8191)

		#expect(MessageTagParser.parsedTags(fromSection: oversized).tags.isEmpty)
	}

	/// The cap counts the `@` and the trailing space the parser never sees.
	@Test
	func tagSectionsAtTheLimitAreStillParsed() {
		let value = String(repeating: "b", count: MessageTagParser.maximumSectionLength - 4)
		let section = "a=" + value

		#expect(("@" + section + " ").utf8.count == MessageTagParser.maximumSectionLength)
		#expect(MessageTagParser.parsedTags(fromSection: section).tags == ["a": value])
		#expect(MessageTagParser.parsedTags(fromSection: section + "b").tags.isEmpty)
	}
}
