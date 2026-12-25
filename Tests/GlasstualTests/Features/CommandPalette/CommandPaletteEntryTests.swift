// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The lines a row draws and what VoiceOver reads for it.
@MainActor
@Suite("Command palette rows")
struct CommandPaletteEntryTests {
	private func conversation(network: String = "Libera.Chat", highlights: Int = 0, unread: Int = 0) -> CommandPaletteEntry {
		CommandPaletteEntry(
			conversationID: "id", name: "#swift", networkName: network, highlightCount: highlights, unreadCount: unread
		)
	}

	@Test("A channel is titled by the network it is on, and by itself when it has none")
	func titleNamesTheNetworkOnlyWhenThereIsOne() {
		#expect(conversation().title == "#swift on Libera.Chat")
		#expect(conversation(network: "").title == "#swift")
	}

	@Test("Only the counts that are not zero are named")
	func detailNamesWhatThereIsToCount() throws {
		#expect(conversation().detail == nil)

		let unreadOnly = try #require(conversation(unread: 4).detail)
		#expect(unreadOnly.contains("4"))
		#expect(unreadOnly.localizedCaseInsensitiveContains("highlight") == false)

		let highlightsOnly = try #require(conversation(highlights: 2).detail)
		#expect(highlightsOnly.localizedCaseInsensitiveContains("highlight"))
		#expect(highlightsOnly.localizedCaseInsensitiveContains("unread") == false)

		let both = try #require(conversation(highlights: 2, unread: 4).detail)
		#expect(both.localizedCaseInsensitiveContains("highlight"))
		#expect(both.localizedCaseInsensitiveContains("unread"))
	}

	@Test("VoiceOver reads the title, the second line, the kind and the state")
	func spokenDescription() {
		var entry = CommandPaletteEntry(
			action: .menuCommand(.modifyTopic), title: "Modify Topic…", detail: "Channel", symbolName: "command", searchTerms: []
		)
		#expect(entry.spokenDescription == "Modify Topic…, Channel, Menu command")
		entry.isOn = true
		entry.isEnabled = false
		#expect(entry.spokenDescription == "Modify Topic…, Channel, Menu command, On, Not available now")
	}
}
