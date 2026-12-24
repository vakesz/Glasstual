// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// Migrated from the Objective-C SendingMessage test suite.
@MainActor
@Suite("Outgoing message building")
struct SendingMessageTests {
	@Test("A command without tags goes out under its wire name with a trailing last argument")
	func commandWithoutTagsIsUnchanged() throws {
		#expect(
			try SendingMessage.string(command: .privmsg, arguments: ["#c", "hello world"], tags: nil)
				== "PRIVMSG #c :hello world"
		)
		#expect(
			try SendingMessage.string(command: .privmsg, arguments: ["#c", "hi"], tags: [:])
				== "PRIVMSG #c :hi"
		)
	}

	/** The command index fixes where PRIVMSG's colon goes; it says nothing about
	 a CAP REQ that names several capabilities. The trailing parameter still has
	 to carry the colon, or the server keeps the first name and drops the rest. */
	@Test("A last argument with spaces is written as a trailing parameter even for an indexed command")
	func spacedLastArgumentIsTrailingRegardlessOfIndex() throws {
		#expect(
			try SendingMessage.string(command: .cap, arguments: ["REQ", "account-notify away-notify server-time"])
				== "CAP REQ :account-notify away-notify server-time"
		)
		#expect(try SendingMessage.string(command: .cap, arguments: ["REQ", "multi-prefix"]) == "CAP REQ multi-prefix")
		#expect(try SendingMessage.string(command: .cap, arguments: ["LS", "302"]) == "CAP LS 302")
		#expect(try SendingMessage.string(command: .cap, arguments: ["END"]) == "CAP END")
	}

	@Test("Tags are written in key order with the reserved characters escaped")
	func tagsAreSerializedSortedAndEscaped() throws {
		let tags = ["+typing": "active", "+draft/reply": "a b;c\\d\r\n", "flag": ""]

		#expect(
			SendingMessage.string(messageTags: tags)
				== "+draft/reply=a\\sb\\:c\\\\d\\r\\n;+typing=active;flag"
		)
		#expect(
			try SendingMessage.string(command: .tagmsg, arguments: ["#c"], tags: tags)
				== "@+draft/reply=a\\sb\\:c\\\\d\\r\\n;+typing=active;flag TAGMSG #c"
		)
	}

	@Test("A line built from tags parses back into the same tags")
	func tagEscapingRoundTrips() throws {
		let tags = [
			"a": "plain",
			"b": "semi;colon",
			"c": "with space",
			"d": "back\\slash",
			"e": "line\r\nbreak",
			"f": "trailing\\",
			"g": "unicode ✓",
			"h": "",
			// A value that already spells out escape sequences: the encoder has to
			// escape the backslashes so the decoder reads them back verbatim.
			"i": "a;b \r\n\\s\\:end\\",
		]
		let line = try SendingMessage.string(command: .tagmsg, arguments: ["#c"], tags: tags)
		let message = try #require(Message(line: line))

		#expect(message.command == "TAGMSG")
		#expect(message.messageTags == tags)
	}

	/// A receiver splits the line on the space scalar, so a combining mark
	/// after the space does not make it part of the word.
	@Test("A space under a combining mark still separates parameters")
	func combiningMarksDoNotHideDelimiters() throws {
		#expect(throws: SendingMessage.ArgumentError.malformedMiddleArgument(index: 1)) {
			try SendingMessage.string(command: .mode, arguments: ["#c", "a \u{301}b", "x"])
		}
		#expect(throws: SendingMessage.ArgumentError.malformedMiddleArgument(index: 0)) {
			try SendingMessage.string(command: .mode, arguments: [":\u{301}c", "x"])
		}

		let line = try SendingMessage.string(command: .mode, arguments: ["#c", "a \u{301}b"])
		#expect(Array(line.unicodeScalars) == Array("MODE #c :a \u{301}b".unicodeScalars))
	}

	@Test("A tag value with a delimiter under a combining mark round-trips", arguments: ["a;\u{301}b", "a \u{301}b", "\\\u{301}"])
	func combiningMarksSurviveTagEscaping(_ value: String) throws {
		let line = try SendingMessage.string(command: .tagmsg, arguments: ["#c"], tags: ["k": value, "z": "last"])
		let message = try #require(Message(line: line))

		#expect(message.messageTags == ["k": value, "z": "last"])
		#expect(message.params == ["#c"])
	}

	/// The transport is what turns a chat-history request into a line, so a
	/// labelled one gets its tag through the same path as any other tagged
	/// command.
	@Test("A labelled chat history request carries its tag and its own arguments")
	func chatHistoryRequestsAreTaggedByTheTransport() throws {
		#expect(
			try SendingMessage.string(
				command: .chathistory,
				arguments: ["BEFORE", "#swift", "timestamp=2026-08-26T12:00:00.000Z", "50"],
				tags: ["label": "history-1"]
			) == "@label=history-1 CHATHISTORY BEFORE #swift timestamp=2026-08-26T12:00:00.000Z 50"
		)
	}

	/// An empty metadata value is a value; a missing one is a removal.
	@Test("METADATA SET with an empty value keeps a trailing parameter, and removal has none")
	func metadataEmptyValueAndRemoval() throws {
		#expect(
			try SendingMessage.string(command: .metadata, arguments: ["*", "SET", "display-name", ""])
				== "METADATA * SET display-name :"
		)
		#expect(
			try SendingMessage.string(command: .metadata, arguments: ["*", "SET", "display-name"])
				== "METADATA * SET display-name"
		)
		#expect(
			try SendingMessage.string(command: .metadata, arguments: ["*", "SET", "display-name", "Ada Lovelace"])
				== "METADATA * SET display-name :Ada Lovelace"
		)
	}

	@Test("A REGISTER password with spaces travels as the trailing parameter")
	func registerPasswordWithSpaces() throws {
		#expect(
			try SendingMessage.string(command: .register, arguments: ["*", "*", "a b c"])
				== "REGISTER * * :a b c"
		)
		#expect(try SendingMessage.string(command: .verify, arguments: ["mara", "123"]) == "VERIFY mara 123")
	}
}
