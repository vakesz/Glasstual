// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// The vendored `ircdocs/parser-tests` corpus, read out of the test bundle.
///
/// The corpus is the community's reading of RFC 1459 §2.3.1 and the IRCv3
/// message-tags grammar, so it is the closest thing to an executable
/// specification for the wire format.
nonisolated enum IRCSpecCorpus {
	/// A bundle-resident anchor: Swift Testing suites are structs, so there is
	/// no test class to hand to `Bundle(for:)`.
	private final class Anchor {}

	nonisolated struct MissingResource: Error, CustomStringConvertible {
		let name: String

		var description: String {
			"Corpus resource \(name).json is missing from the test bundle"
		}
	}

	private struct Corpus<Element: Decodable>: Decodable {
		let tests: [Element]
	}

	static func load<Case: Decodable>(_ name: String, as _: Case.Type) throws -> [Case] {
		let bundle = Bundle(for: Anchor.self)

		guard let url = bundle.url(forResource: name, withExtension: "json") else {
			throw MissingResource(name: name)
		}

		let data = try Data(contentsOf: url)

		return try JSONDecoder().decode(Corpus<Case>.self, from: data).tests
	}
}

/// `ircdocs/parser-tests` msg-split: splitting a line into tags, source, verb
/// and parameters. RFC 1459 §2.3.1 with the IRCv3 message-tags prelude.
nonisolated struct IRCSpecMessageSplitCase: Decodable, CustomTestStringConvertible {
	nonisolated struct Atoms: Decodable {
		let tags: [String: String]?
		let source: String?
		let verb: String?
		let params: [String]?
	}

	let input: String
	let atoms: Atoms

	var testDescription: String {
		input.debugDescription
	}
}

/// `ircdocs/parser-tests` msg-join: assembling atoms back into a line.
nonisolated struct IRCSpecMessageJoinCase: Decodable, CustomTestStringConvertible {
	nonisolated struct Atoms: Decodable {
		let tags: [String: String]?
		let source: String?
		let verb: String?
		let params: [String]?
	}

	let desc: String?
	let atoms: Atoms
	let matches: [String]

	var testDescription: String {
		desc ?? matches.first ?? "msg-join"
	}
}

/// `ircdocs/parser-tests` userhost-split: splitting a prefix into
/// nick/user/host, per RFC 2812 §2.3.1.
nonisolated struct IRCSpecUserhostSplitCase: Decodable, CustomTestStringConvertible {
	nonisolated struct Atoms: Decodable {
		let nick: String?
		let user: String?
		let host: String?
	}

	let source: String
	let atoms: Atoms

	var testDescription: String {
		source.debugDescription
	}
}

/// `ircdocs/parser-tests` mask-match: glob matching of `nick!user@host` masks.
nonisolated struct IRCSpecMaskMatchCase: Decodable, CustomTestStringConvertible {
	let mask: String
	let matches: [String]?
	let fails: [String]?

	var testDescription: String {
		mask.debugDescription
	}
}

/// `ircdocs/parser-tests` validate-hostname.
nonisolated struct IRCSpecHostnameCase: Decodable, CustomTestStringConvertible {
	let host: String
	let valid: Bool

	var testDescription: String {
		"\(host.debugDescription) -> \(valid)"
	}
}

@Suite("ircdocs/parser-tests corpus")
@MainActor
struct IRCSpecParserCorpusTests {
	// MARK: - msg-split

	nonisolated static let splitCases: [IRCSpecMessageSplitCase] =
		(try? IRCSpecCorpus.load("msg-split", as: IRCSpecMessageSplitCase.self)) ?? []

	@Test("The corpus files reached the test bundle")
	func corpusIsBundled() throws {
		#expect(try IRCSpecCorpus.load("msg-split", as: IRCSpecMessageSplitCase.self).count == 35)
		#expect(try IRCSpecCorpus.load("msg-join", as: IRCSpecMessageJoinCase.self).count == 18)
		#expect(try IRCSpecCorpus.load("userhost-split", as: IRCSpecUserhostSplitCase.self).count == 7)
		#expect(try IRCSpecCorpus.load("mask-match", as: IRCSpecMaskMatchCase.self).count == 6)
		#expect(try IRCSpecCorpus.load("validate-hostname", as: IRCSpecHostnameCase.self).count == 19)
	}

	/// RFC 1459 §2.3.1: `[':' prefix SPACE] command [params] CRLF`, read
	/// through `LineParser` the way the socket reader does.
	@Test("msg-split", arguments: splitCases)
	func lineSplitsIntoAtoms(_ testCase: IRCSpecMessageSplitCase) throws {
		let parsed = try #require(LineParser.parsedLine(fromLine: testCase.input))

		if let verb = testCase.atoms.verb {
			#expect(parsed.command.caseInsensitiveCompare(verb) == .orderedSame)
		}

		#expect(parsed.senderSection == testCase.atoms.source)
		#expect(parsed.parameters == (testCase.atoms.params ?? []))

		guard let expectedTags = testCase.atoms.tags else {
			#expect(parsed.messageTagSection == nil)
			return
		}

		let section = try #require(parsed.messageTagSection)

		#expect(MessageTagParser.parsedTags(fromSection: section).tags == expectedTags)
	}

	// MARK: - msg-join

	nonisolated static let joinCases: [IRCSpecMessageJoinCase] =
		(try? IRCSpecCorpus.load("msg-join", as: IRCSpecMessageJoinCase.self)) ?? []

	/// The corpus' candidate lines, rewritten the two ways a session's own line
	/// legitimately differs from them: it never writes a source, and RFC 1459
	/// §2.3 commands are case-insensitive, so `SendingMessage` upper-cases.
	private static func candidateLines(_ testCase: IRCSpecMessageJoinCase) -> [String] {
		testCase.matches.map { candidate in
			var prelude = ""
			var body = Substring(candidate)

			// The tag section, if any, stays exactly as the corpus wrote it.
			if body.first == "@", let space = body.firstIndex(of: " ") {
				prelude = String(body[...space])
				body = body[body.index(after: space)...]
			}

			if let source = testCase.atoms.source, body.hasPrefix(":\(source) ") {
				body = body.dropFirst(source.count + 2)
			}

			guard let verb = testCase.atoms.verb, body.hasPrefix(verb) else {
				return prelude + body
			}

			return prelude + verb.uppercased() + body.dropFirst(verb.count)
		}
	}

	/// The session's own encoder has to produce one of the encodings the corpus
	/// accepts for the same atoms.
	@Test("msg-join", arguments: joinCases)
	func atomsJoinIntoAnAcceptedLine(_ testCase: IRCSpecMessageJoinCase) throws {
		let verb = try #require(testCase.atoms.verb)
		let line = try SendingMessage.string(
			wireCommand: verb,
			arguments: testCase.atoms.params,
			tags: testCase.atoms.tags
		)

		#expect(Self.candidateLines(testCase).contains(line))
	}

	/// Whatever encoding the session picks, reading it back has to recover the
	/// atoms it started from: msg-join and msg-split are two halves of one
	/// grammar.
	@Test("msg-join round trips through msg-split", arguments: joinCases)
	func joinedLineParsesBackIntoItsAtoms(_ testCase: IRCSpecMessageJoinCase) throws {
		let verb = try #require(testCase.atoms.verb)
		let line = try SendingMessage.string(
			wireCommand: verb,
			arguments: testCase.atoms.params,
			tags: testCase.atoms.tags
		)
		let parsed = try #require(LineParser.parsedLine(fromLine: line))

		#expect(parsed.command.caseInsensitiveCompare(verb) == .orderedSame)
		#expect(parsed.parameters == (testCase.atoms.params ?? []))

		guard let expectedTags = testCase.atoms.tags else {
			#expect(parsed.messageTagSection == nil)
			return
		}

		let section = try #require(parsed.messageTagSection)

		#expect(MessageTagParser.parsedTags(fromSection: section).tags == expectedTags)
	}

	/// RFC 1459 2.3.1: the trailing parameter may be empty, and msg-join says
	/// it is written as a bare colon. A middle parameter has no such form, so
	/// an empty one is refused rather than written as nothing.
	@Test("msg-join: an empty trailing parameter is written as ':'")
	func emptyTrailingParameterIsWrittenAsAColon() throws {
		#expect(try SendingMessage.string(wireCommand: "foo", arguments: ["bar", "baz", ""]) == "FOO bar baz :")
		#expect(try SendingMessage.string(command: .away, arguments: [""]) == "AWAY :")
		#expect(throws: SendingMessage.ArgumentError.self) {
			try SendingMessage.string(wireCommand: "foo", arguments: ["bar", "", "baz"])
		}
	}

	// MARK: - userhost-split

	nonisolated static let userhostCases: [IRCSpecUserhostSplitCase] =
		(try? IRCSpecCorpus.load("userhost-split", as: IRCSpecUserhostSplitCase.self)) ?? []

	/// RFC 2812 §2.3.1 `prefix = servername / (nickname [[ "!" user ] "@" host ])`.
	/// Both bracketed halves are optional, so a source carrying an `@` names a
	/// user and so does a bare nickname; the grammar reaches `!user` only through
	/// `@host`, so a source with a user half and no host names nobody.
	@Test("userhost-split", arguments: userhostCases)
	func hostmaskSplitsIntoAtoms(_ testCase: IRCSpecUserhostSplitCase) throws {
		let parsed = Prefix.user(parsing: testCase.source, maximumNicknameLength: 50)

		guard testCase.atoms.host != nil else {
			guard testCase.atoms.user == nil else {
				#expect(parsed == nil, "a user half with no host names nobody")
				return
			}

			let bareNickname = try #require(parsed, "a bare nickname is a prefix of its own")

			#expect(bareNickname.isServer == false)
			#expect(bareNickname.nickname == testCase.atoms.nick)
			#expect(bareNickname.username == nil)
			#expect(bareNickname.address == nil)
			#expect(bareNickname.hostmask == testCase.source)
			return
		}

		let prefix = try #require(parsed)

		#expect(prefix.isServer == false)
		#expect(prefix.nickname == testCase.atoms.nick)
		#expect(prefix.username == testCase.atoms.user)
		#expect(prefix.address == testCase.atoms.host)
		#expect(prefix.hostmask == testCase.source)
	}

	/// The same rule read off the wire: a `nick@host` prefix names a user, so
	/// the message is not filed as one the server sent.
	@Test("userhost-split: a nick@host prefix on a real line names a user")
	func partialPrefixesOnTheWireNameAUser() throws {
		let session = TestServerSession()
		let message = try #require(Message(line: ":coolguy@127.0.0.1 PRIVMSG #chan :hi", on: session))

		#expect(message.sender.isServer == false)
		#expect(message.senderNickname == "coolguy")
		#expect(message.sender.username == nil)
		#expect(message.sender.address == "127.0.0.1")
	}

	/** A prefix that cannot name a user is still a server name, and the whole
	 prefix stays the "nickname" the console prints.

	 A server name is told apart from a bare nickname by its dot, which the
	 nickname grammar has no room for. `coolguy!ag` carries a user half the
	 grammar only reaches through `@host`, and `*` is not a nickname at all. */
	@Test(
		"userhost-split: a source with no host stays a server name",
		arguments: ["irc.example.org", "coolguy!ag", "*"]
	)
	func sourcesWithoutAHostStayServerNames(_ source: String) throws {
		let session = TestServerSession()
		let message = try #require(Message(line: ":\(source) NOTICE * :hello", on: session))

		#expect(message.sender.isServer)
		#expect(message.senderNickname == source)
	}

	/// A server relaying a NICK or a QUIT it generated itself may name the person
	/// and nothing else. Filed as a server, the line reached no ignore rule, no
	/// notification and no query.
	@Test("userhost-split: a bare nickname on a real line names a user")
	func bareNicknameOnTheWireNamesAUser() throws {
		let session = TestServerSession()
		let message = try #require(Message(line: ":coolguy NOTICE * :hello", on: session))

		#expect(message.sender.isServer == false)
		#expect(message.senderNickname == "coolguy")
		#expect(message.sender.username == nil)
		#expect(message.sender.address == nil)
	}

	// MARK: - mask-match

	nonisolated static let maskCases: [IRCSpecMaskMatchCase] =
		(try? IRCSpecCorpus.load("mask-match", as: IRCSpecMaskMatchCase.self)) ?? []

	@Test("mask-match", arguments: maskCases)
	func masksMatchTheExpectedHostmasks(_ testCase: IRCSpecMaskMatchCase) {
		let matcher = AddressBookEntryMatcher(entryType: .ignore, hostmask: testCase.mask)

		for subject in testCase.matches ?? [] {
			#expect(matcher.matches(hostmask: subject), "\(testCase.mask) should match \(subject)")
		}

		for subject in testCase.fails ?? [] {
			#expect(
				matcher.matches(hostmask: subject) == false,
				"\(testCase.mask) should not match \(subject)"
			)
		}
	}

	// MARK: - validate-hostname

	nonisolated static let hostnameCases: [IRCSpecHostnameCase] =
		(try? IRCSpecCorpus.load("validate-hostname", as: IRCSpecHostnameCase.self)) ?? []

	/// The corpus notes that hostname validation is a server-side job and that
	/// sessions should take whatever the server sends. Glasstual agrees: the
	/// only client-side check is that an address is non-empty and free of the
	/// characters that cannot survive the wire, so every corpus hostname the
	/// server could actually send has to be accepted.
	@Test("validate-hostname: no valid hostname is rejected", arguments: hostnameCases)
	func validHostnamesAreAccepted(_ testCase: IRCSpecHostnameCase) {
		guard testCase.valid else {
			return
		}

		#expect(Hostmask.isValidAddress(testCase.host))
	}

	/// The half of the corpus a session does enforce: an address that is empty
	/// or carries a space can never have come off the wire inside a prefix.
	@Test("validate-hostname: unusable hostnames are rejected", arguments: hostnameCases)
	func unusableHostnamesAreRejected(_ testCase: IRCSpecHostnameCase) {
		guard testCase.valid == false else {
			return
		}

		let unusable = testCase.host.isEmpty || testCase.host.contains(" ")

		#expect(Hostmask.isValidAddress(testCase.host) == (unusable == false))
	}
}
