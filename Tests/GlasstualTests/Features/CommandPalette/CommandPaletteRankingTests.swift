// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Which rows a query shows, and in which order.
@MainActor
@Suite("Command palette ranking")
struct CommandPaletteRankingTests {
	private func conversation(_ name: String, on network: String = "Example", selected: Bool = false) -> CommandPaletteEntry {
		CommandPaletteEntry(
			conversationID: "\(network)/\(name)", name: name, networkName: network, isOnSelectedServer: selected
		)
	}

	private func menu(
		_ command: MenuCommand, _ title: String, in path: String = "Channel", isEnabled: Bool = true
	) -> CommandPaletteEntry {
		CommandPaletteEntry(
			action: .menuCommand(command), title: title, detail: path, symbolName: "command",
			searchTerms: [title, path], isEnabled: isEnabled
		)
	}

	private func slash(_ name: String, _ description: String = "Description") -> CommandPaletteEntry {
		CommandPaletteEntry(
			slashCommand: SlashCommandSuggestion(
				name: name, description: description, syntax: "/\(name) [text]", argumentHint: "", isScript: false
			),
			isEnabled: true
		)
	}

	private func settings(_ pane: SettingsPane, _ labels: [String]) -> CommandPaletteEntry {
		CommandPaletteEntry(action: .settings(pane), title: labels[0], symbolName: "gearshape", searchTerms: labels)
	}

	private func titles(_ entries: [CommandPaletteEntry], _ query: String) -> [String] {
		CommandPaletteRanking.matches(entries, query: query).map(\.title)
	}

	@Test("A beginning beats a word's beginning, which beats a word's middle, which beats scattered letters")
	func tiers() {
		let entries = [
			conversation("s-w-i-f-t", on: ""), conversation("#unswift", on: ""),
			conversation("#learn-swift", on: ""), conversation("#swiftui", on: ""),
		]
		#expect(titles(entries, "swift") == ["#swiftui", "#learn-swift", "#unswift", "s-w-i-f-t"])
	}

	@Test("Scattered letters find conversations only, and only when they are close enough")
	func scatteredLetters() {
		#expect(titles([menu(.modifyTopic, "s-w-i-f-t"), slash("s-w-i-f-t")], "swift").isEmpty)
		#expect(titles([conversation("a-long-name-with-few-of-them", on: "")], "awm").isEmpty)
	}

	@Test("Case, accents and a leading mark are ignored", arguments: ["CAFE", "café", "#cafe", " cafe "])
	func comparison(query: String) {
		#expect(titles([conversation("#Café", on: "")], query) == ["#Café"])
	}

	@Test("Every typed word has to be found, in any of a row's terms")
	func severalWords() {
		let entries = [menu(.modifyTopic, "Modify Topic…"), menu(.addChannel, "Add Channel…", in: "Server")]
		#expect(titles(entries, "chan top") == ["Modify Topic…"])
		#expect(titles(entries, "topic server").isEmpty)
	}

	@Test("What cannot be chosen comes last, however well it matches")
	func unavailableIsLast() {
		let entries = [menu(.modifyTopic, "Topic", isEnabled: false), conversation("#off-topic", on: "")]
		#expect(titles(entries, "topic") == ["#off-topic", "Topic"])
	}

	@Test("Equal matches are listed by kind")
	func kinds() {
		let entries = [settings(.style, ["Style"]), slash("style"), menu(.modes, "Style"), conversation("#style", on: "")]
		#expect(titles(entries, "style") == ["#style", "Style", "/style [text]", "Style"])
	}

	@Test("The selected server's conversations come first and the others are still listed")
	func selectedServerIsFirst() {
		let entries = [
			conversation("#swift", on: "Far"), conversation("#swift-evolution", on: "Near", selected: true),
		]
		#expect(titles(entries, "swift") == ["#swift-evolution on Near", "#swift on Far"])
	}

	@Test("Equal matches keep the order they came in")
	func tiesKeepTheirOrder() {
		let entries = ["Topic A", "Topic B", "Topic C"].map { menu(.modifyTopic, $0) }
		#expect(titles(entries, "topic") == ["Topic A", "Topic B", "Topic C"])
	}

	@Test("A slash limits the list to slash commands, the exact name first", arguments: [
		("/", ["/m [text]", "/me [text]", "/msg [text]"]),
		("/m", ["/m [text]", "/me [text]", "/msg [text]"]),
		("/ME", ["/me [text]"]),
		("/me waves", ["/me [text]"]),
		("/ms waves", []),
		("//me", []),
	])
	func slashQueries(query: String, expected: [String]) {
		let entries = [conversation("#me"), menu(.modes, "Me"), slash("me"), slash("m"), slash("msg")]
			.sorted { $0.title < $1.title }
		#expect(titles(entries, query) == expected)
	}

	@Test("A slash command is also found by its name and its description")
	func slashCommandsWithoutTheSlash() {
		let entries = [slash("topic", "Changes the channel's subject")]
		#expect(titles(entries, "topic").count == 1)
		#expect(titles(entries, "subject").count == 1)
	}

	@Test("A Settings page says which setting was found, and nothing when its title was")
	func settingsDetail() {
		let page = settings(.style, ["Style", "Transcript Font", "Line Spacing"])
		#expect(CommandPaletteRanking.matches([page], query: "spacing").first?.detail == "Line Spacing")
		#expect(CommandPaletteRanking.matches([page], query: "style font").first?.detail == "Transcript Font")
		#expect(CommandPaletteRanking.matches([page], query: "style").first?.detail == nil)
	}

	@Test("An empty query shows nothing", arguments: ["", "  "])
	func emptyQuery(query: String) {
		#expect(titles([conversation("#swift"), slash("topic")], query).isEmpty)
	}
}
