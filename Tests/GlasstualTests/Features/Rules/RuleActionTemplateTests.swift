// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// A chat filter's action is a user-authored template that a remote message is
/// substituted into, and every line of it that starts with a slash is sent as a
/// command. Everything here is about keeping the remote half of that inert.
@Suite("Rule action template")
struct RuleActionTemplateTests {
	/// A line beginning with a slash is a command, and every one of these
	/// separators is legal in an IRC message body.
	@Test(
		"A separator in a remote message cannot start a command",
		arguments: [
			(name: "line feed", scalar: "\n"),
			(name: "carriage return", scalar: "\r"),
			(name: "vertical tab", scalar: "\u{000B}"),
			(name: "form feed", scalar: "\u{000C}"),
			(name: "next line", scalar: "\u{0085}"),
			(name: "line separator", scalar: "\u{2028}"),
			(name: "paragraph separator", scalar: "\u{2029}"),
		]
	)
	func remoteSeparatorsCannotStartACommand(_ separator: (name: String, scalar: String)) {
		let commands = RuleActionTemplate.commands(
			in: "/say caught one: %_originalMessage_%",
			replacing: ["%_originalMessage_%": "hello\(separator.scalar)/quit goodbye"]
		)

		#expect(commands.count == 1)
		#expect(commands.first?.hasPrefix("say caught one: ") == true)
		#expect(commands.contains { $0.hasPrefix("quit") } == false)
		#expect(commands.first?.contains(separator.scalar) == false)
	}

	/// The same for a value that is nothing but a command, which is the shortest
	/// form of the attack.
	@Test("A remote message that is only a command line is inert")
	func remoteCommandOnlyMessageIsInert() {
		let commands = RuleActionTemplate.commands(
			in: "/msg #ops %_originalMessage_%",
			replacing: ["%_originalMessage_%": "\u{2028}/quit"]
		)

		#expect(commands == ["msg #ops /quit"])
	}

	/// A token in the command word would let whoever wrote the message, or named
	/// the network, choose which command runs; in an argument it is only a value.
	@Test(
		"A token in the command word runs nothing",
		arguments: ["/%_Parameter_1_% #ops", "/ %_originalMessage_%", "/msg%_Parameter_1_% hi", "/%_originalMessage_%"]
	)
	func commandWordMustBeLiteral(template: String) {
		let commands = RuleActionTemplate.commands(
			in: template,
			replacing: ["%_Parameter_1_%": "quit", "%_originalMessage_%": "quit now"]
		)

		#expect(commands.isEmpty)
	}

	@Test("A literal command word still takes tokens as arguments, line by line")
	func literalCommandWordKeepsItsArguments() {
		let commands = RuleActionTemplate.commands(
			in: "/msg %_Parameter_1_% hi\n/%_Parameter_1_%\n/quote PRIVMSG %_Parameter_1_% :%_originalMessage_%",
			replacing: ["%_Parameter_1_%": "#room", "%_originalMessage_%": "hello"]
		)

		#expect(commands == ["msg #room hi", "quote PRIVMSG #room :hello"])
	}

	@Test("The template's own lines are what become commands")
	func templateLinesBecomeCommands() {
		let commands = RuleActionTemplate.commands(
			in: "/say one\r\n/say two\nnot a command\n//escaped\n/",
			replacing: [:]
		)

		#expect(commands == ["say one", "say two"])
	}

	@Test("A token inside a substituted value is not expanded again")
	func substitutedValuesAreNotRescanned() {
		let commands = RuleActionTemplate.commands(
			in: "/say %_originalMessage_% from %_senderHostmask_%",
			replacing: [
				"%_originalMessage_%": "%_senderHostmask_%",
				"%_senderHostmask_%": "alice!user@example.test",
			]
		)

		#expect(commands == ["say %_senderHostmask_% from alice!user@example.test"])
	}

	/// The same property with the token spelled by a numbered parameter.
	@Test("A parameter token inside a message body stays literal")
	func parameterTokenInMessageBodyStaysLiteral() {
		let commands = RuleActionTemplate.commands(
			in: "/say %_originalMessage_%|%_Parameter_0_%",
			replacing: ["%_originalMessage_%": "%_Parameter_0_%", "%_Parameter_0_%": "#secret"]
		)

		#expect(commands == ["say %_Parameter_0_%|#secret"])
	}

	@Test("A token with no value expands to nothing")
	func unknownTokenExpandsToNothing() {
		#expect(
			RuleActionTemplate.commands(in: "/say [%_channelName_%]", replacing: ["%_channelName_%": ""])
				== ["say []"]
		)
	}

	/// The template is the user's, so its own newlines still separate commands;
	/// only what is substituted into it is stripped.
	@Test("A multi-line template still sends every one of its commands")
	func multiLineTemplateStillSendsEveryCommand() {
		let commands = RuleActionTemplate.commands(
			in: "/mode %_channelName_% +b %_senderHostmask_%\n/kick %_channelName_% %_senderNickname_%",
			replacing: [
				"%_channelName_%": "#room",
				"%_senderHostmask_%": "alice!user@example.test",
				"%_senderNickname_%": "alice",
			]
		)

		#expect(commands == ["mode #room +b alice!user@example.test", "kick #room alice"])
	}

	/// Filters are matched against remote text on the main actor, once per
	/// arriving line, so the subject a user-authored pattern sees is bounded.
	@Test("Filter matching is bounded to a message-sized subject")
	func matchingIsBounded() {
		let subject = String(repeating: "a", count: RegularExpression.inputLengthLimit + 32) + "needle"

		#expect(
			RegularExpression.firstMatch(
				of: "needle",
				in: subject,
				withoutCase: true,
				inputLimit: subject.utf16.count
			) == .matched
		)
		#expect(
			RegularExpression.firstMatch(
				of: "needle",
				in: subject,
				withoutCase: true,
				inputLimit: RegularExpression.inputLengthLimit
			) == .unmatched
		)
	}
}
