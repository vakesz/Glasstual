// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// The pack a corpus line should read as.
nonisolated struct XDCCCorpusExpectation: Decodable {
	let bot: String
	let pack: Int
	let filename: String?
}

/// One line of `Fixtures/XDCC/announcements.json`.
nonisolated struct XDCCCorpusLine: Decodable, CustomTestStringConvertible {
	let name: String
	let sender: String
	let text: String
	let expect: XDCCCorpusExpectation?

	var testDescription: String {
		name
	}
}

@Suite("XDCC announcement parser")
struct XDCCAnnouncementParserTests {
	nonisolated struct Corpus: Decodable {
		let cases: [XDCCCorpusLine]
	}

	nonisolated static let corpus: [XDCCCorpusLine] = {
		let url = RepositoryPaths.root.appending(path: "Tests/GlasstualTests/Fixtures/XDCC/announcements.json")
		guard let data = try? Data(contentsOf: url),
		      let corpus = try? JSONDecoder().decode(Corpus.self, from: data)
		else { return [] }
		return corpus.cases
	}()

	@Test("The corpus is present and covers lines with and without a pack")
	func corpusLoads() {
		#expect(Self.corpus.count > 20)
		#expect(Self.corpus.contains { $0.expect != nil })
		#expect(Self.corpus.contains { $0.expect == nil })
	}

	@Test("Each corpus line reads as expected", arguments: corpus)
	func corpusLine(_ line: XDCCCorpusLine) {
		let sender = line.sender.isEmpty ? nil : line.sender
		let expected = line.expect.map { XDCCPackReference(bot: $0.bot, pack: $0.pack, filename: $0.filename) }
		#expect(XDCCAnnouncementParser.parse(line.text.stripIRCEffects, sender: sender) == expected)
	}

	@Test("A line past the length cap is not read")
	func lengthCap() {
		let line = "#1 1x [1K] " + String(repeating: "a", count: XDCCAnnouncementParser.maximumLength)
		#expect(XDCCAnnouncementParser.parse(String(line.prefix(XDCCAnnouncementParser.maximumLength)), sender: "Bot") != nil)
		#expect(XDCCAnnouncementParser.parse(line, sender: "Bot") == nil)
	}

	@Test("A listing line from a sender that is not a plausible nickname is not a pack")
	func implausibleSender() {
		#expect(XDCCAnnouncementParser.parse("#1 1x [1K] file.bin", sender: "-bot") == nil)
		#expect(XDCCAnnouncementParser.parse("#1 1x [1K] file.bin", sender: "#bots") == nil)
	}

	/// The bot an instruction names is whoever posted the line's choice, and a
	/// pack request would go to it: a look-alike name is not read as a bot.
	@Test("An instruction naming a look-alike bot is not read as one")
	func lookAlikeInstructionBot() {
		#expect(XDCCAnnouncementParser.parse("/msg Babot xdcc send #5", sender: "someone") != nil)
		#expect(XDCCAnnouncementParser.parse("/msg \u{0412}\u{0430}bot xdcc send #5", sender: "someone") == nil)
	}

	@Test("Bot names have to be plausible nicknames", arguments: [
		("Bot", true), ("[Bot]", true), ("Music|Bot", true), ("_bot", true),
		("-bot", false), ("#bot", false), ("1bot", false), ("", false), ("bot!x", false), ("bot name", false),
		("Bot-2", true), ("\u{0412}\u{0430}bot", false), ("B\u{0430}t", false), ("Bötchen", false), ("Bot\u{200B}", false),
	])
	func botNames(name: String, plausible: Bool) {
		#expect(XDCCAnnouncementParser.isPlausibleBotName(name) == plausible)
	}
}
