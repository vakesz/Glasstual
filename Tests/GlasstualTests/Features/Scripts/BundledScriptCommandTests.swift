// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("Bundled script commands")
@MainActor
struct BundledScriptCommandTests {
	@Test("moti answers a known name in any case with its emoticon")
	func knownNameGivesItsEmoticon() {
		#expect(BundledScriptCommand.moti.reply(to: "angry3") == .message("ಠ_ಠ"))
		#expect(BundledScriptCommand.moti.reply(to: " Shrug3 ") == .message(#"¯\_(ツ)_/¯"#))
		#expect(BundledScriptCommand.moti.reply(to: "yay") == .message(#"º╲˚\╭ᴖ_ᴖ╮/˚╱º   ＹＡＹ！"#))
	}

	@Test("moti lists every name when it does not know the one it was given", arguments: ["", "nope"])
	func unknownNameListsTheNames(input: String) {
		guard case let .usage(text) = BundledScriptCommand.moti.reply(to: input) else {
			Issue.record("An unknown name should print the usage")
			return
		}

		let names = BundledScriptCommand.emoticons.map(\.name)
		#expect(Set(names).count == names.count)
		#expect(text.contains(names.joined(separator: ", ")))
	}

	@Test("A reply goes to the conversation the command was typed in, and nowhere without one")
	func replyNeedsAConversation() throws {
		let session = TestServerSession()
		session.setConnectionTransportForTesting(.connected)
		_ = try #require(session.findConversationOrCreate("#scripts"))

		session.execute(BundledScriptCommand.moti, input: "wave", target: nil)
		session.execute(BundledScriptCommand.moti, input: "nope", target: "#scripts")
		#expect(session.sentLines.count == 0)

		session.execute(BundledScriptCommand.moti, input: "wave", target: "#scripts")
		#expect(session.sentLines as? [String] == ["PRIVMSG #scripts :<o/"])
	}
}
