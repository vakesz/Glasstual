// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Tag handling that depends on the capabilities a session negotiated.
@MainActor
struct MessageTagCorpusTests {
	@Test
	func messageWithoutSessionKeepsTagsButNoBatchOrTime() throws {
		let line = "@time=2021-01-01T00:00:00.000Z;msgid=m1;batch=b1;label=l1"
			+ " :nick!user@host PRIVMSG #chan :hi"
		let message = try #require(Message(line: line))

		#expect(message.messageTags?["label"] == "l1")
		#expect(message.messageTags?["batch"] == "b1")
		#expect(message.messageIdentifier == "m1")
		/* Without the capabilities the tags are carried, not acted upon. */
		#expect(message.batchToken == nil)
		#expect(message.isReplayed == false)
	}

	nonisolated struct BatchCase: Sendable {
		let tagSection: String
		let token: String?

		init(_ tagSection: String, _ token: String?) {
			self.tagSection = tagSection
			self.token = token
		}
	}

	/// Batch tokens are restricted to the characters the specification allows.
	@Test(arguments: [
		BatchCase("batch=abc_1-2", "abc_1-2"),
		BatchCase("batch=ABC123", "ABC123"),
		BatchCase("batch=bad+token", nil),
		BatchCase("batch=bad/token", nil),
		BatchCase("msgid=only", nil),
	])
	func batchTokenIsValidated(testCase: BatchCase) throws {
		let session = TestServerSession()
		session.enableCapability(.batch)

		let line = "@\(testCase.tagSection) :nick!user@host PRIVMSG #chan :hi"
		let message = try #require(Message(line: line, on: session))

		#expect(message.batchToken == testCase.token)
	}

	@Test
	func sequenceStartsAtTheSecondParameterWhenThereIsOne() throws {
		let message = try #require(Message(line: ":irc.example.org 372 me :- motd line"))

		#expect(message.sequence == "- motd line")
		#expect(message.param(at: 0) == "me")
		#expect(message.param(at: 9) == "")
	}
}
