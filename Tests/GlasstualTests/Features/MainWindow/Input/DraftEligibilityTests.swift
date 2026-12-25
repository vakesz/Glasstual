// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Draft eligibility")
struct DraftEligibilityTests {
	/// Whether `text`, typed in a conversation of that name, may be stored.
	private func mayStore(
		_ text: String, reply: InputReply? = nil, in name: String, of kind: ConversationKind
	) throws -> Bool {
		let session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"], nicknamePassword: nil)
		defer { session.stopAllTimers() }
		let conversation = try #require(session.findConversationOrCreate(name, as: kind))
		return DraftEligibility.mayStore(
			InputDraft(text: NSAttributedString(string: text), reply: reply, edited: .now), in: conversation
		)
	}

	@Test("Messages may be stored, and nothing that is or may be a credential is", arguments: [
		("hello", true), ("two\nlines", true), ("//text", true), ("see /etc/hosts", true),
		("", false), (" \n\t", false),
		("/msg NickServ identify hunter2", false), ("/oper ada hunter2", false), ("/quote PASS hunter2", false),
		("  /pass hunter2", false), ("hello\n/ns identify hunter2", false), ("hello\u{2028}/pass hunter2", false),
		("/me waves", false), ("/ascript hunter2", false), ("/", false),
	])
	func textInAChannel(text: String, isStored: Bool) throws {
		#expect(try mayStore(text, in: "#swift", of: .channel) == isStored)
	}

	@Test("Nothing said to a service is stored, whatever it says", arguments: [
		"NickServ", "nickserv", "ChanServ", "Q@CServe.quakenet.org", "BouncerServ", "*status", "*nickserv",
	])
	func services(name: String) throws {
		#expect(try mayStore("hello", in: name, of: .direct) == false)
		#expect(try mayStore(
			"hello", reply: .message(identifier: "1", nickname: name, excerpt: nil), in: "#swift", of: .channel
		) == false)
	}

	@Test("A reply is stored in public and never in private")
	func replies() throws {
		#expect(try mayStore(
			"hello", reply: .message(identifier: "1", nickname: "Alice", excerpt: nil), in: "#swift", of: .channel
		))
		#expect(try mayStore(
			"hello", reply: .privately(to: "Alice", messageIdentifier: "1", excerpt: nil), in: "#swift", of: .channel
		) == false)
	}

	@Test("A line the transcript would mask is not stored in a channel named like a service either")
	func maskedLine() throws {
		#expect(try mayStore("hi\nidentify hunter2", in: "#&serv", of: .channel) == false)
		#expect(try mayStore("hi", in: "#&serv", of: .channel))
	}

	@Test("Only channels and conversations with a person are stored", arguments: ConversationKind.allCases)
	func kinds(kind: ConversationKind) throws {
		#expect(try mayStore("hello", in: "ada", of: kind) == [.channel, .direct].contains(kind))
	}
}
