// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("Reaction client tags")
struct ReactionChangeTests {
	@Test("Each tag names its change")
	func tagsAreRead() {
		#expect(ReactionChange(tags: ["+draft/react": "👍"]) == .added("👍"))
		#expect(ReactionChange(tags: ["+draft/unreact": "👍"]) == .withdrawn("👍"))
	}

	@Test("No reaction, an empty one and both at once ask for nothing", arguments: [
		nil, [:], ["+draft/react": ""], ["+draft/unreact": ""], ["draft/react": "👍"],
		["+draft/react": "👍", "+draft/unreact": "👍"], ["+draft/react": "👍", "+draft/unreact": ""],
	] as [[String: String]?])
	func nothingIsAsked(_ tags: [String: String]?) {
		#expect(ReactionChange(tags: tags) == nil)
	}

	@Test("A change is sent under the tag it is read from", arguments: [
		ReactionChange.added("👍"), .withdrawn("👍"),
	])
	func roundTrip(_ change: ReactionChange) {
		#expect(ReactionChange(tags: [change.tag.name: change.tag.value]) == change)
	}
}
