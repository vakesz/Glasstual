// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("reply client tag")
struct ReplyTagTests {
	@Test("Both spellings are read", arguments: ["+reply", "+draft/reply"])
	func bothSpellingsAreRead(_ name: String) {
		#expect(ReplyTag.identifier(in: [name: "abc"]) == "abc")
	}

	@Test("The ratified spelling wins, unless it is empty")
	func ratifiedSpellingWins() {
		#expect(ReplyTag.identifier(in: ["+reply": "new", "+draft/reply": "old"]) == "new")
		#expect(ReplyTag.identifier(in: ["+reply": "", "+draft/reply": "old"]) == "old")
	}

	@Test("Tags without a message to answer name none", arguments: [
		nil, [:], ["+reply": ""], ["reply": "abc"], ["draft/reply": "abc"],
	] as [[String: String]?])
	func nothingToAnswer(_ tags: [String: String]?) {
		#expect(ReplyTag.identifier(in: tags) == nil)
	}

	@Test("A reply is sent under both spellings")
	func bothSpellingsAreSent() {
		#expect(ReplyTag.tags(for: "abc") == ["+reply": "abc", "+draft/reply": "abc"])
	}
}
