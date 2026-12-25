// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What the arrow keys do and what choosing a row does, driven through the
/// model's sources rather than a running window.
@MainActor
@Suite("Command palette model")
struct CommandPaletteModelTests {
	/// What a test's palette lists and what was asked of it.
	private final class Application {
		var conversations: [Conversation] = []
		var commands: [CommandPaletteEntry] = []
		var performed: [CommandPaletteEntry.Action] = []
		var queries: [String] = []

		func makeModel() -> CommandPaletteModel {
			CommandPaletteModel(sources: CommandPaletteSources(
				conversations: { self.conversations },
				menuCommands: { self.commands },
				perform: { action, query in
					self.performed.append(action)
					self.queries.append(query)
				}
			))
		}
	}

	private func channel(_ name: String) -> Conversation {
		Conversation(config: ConversationConfig.seed(withName: name))
	}

	private func command(_ command: MenuCommand, _ title: String, isEnabled: Bool = true) -> CommandPaletteEntry {
		CommandPaletteEntry(
			action: .menuCommand(command), title: title, symbolName: "command", searchTerms: [title], isEnabled: isEnabled
		)
	}

	@Test("Arrow keys stop at either end of the list rather than wrapping")
	func relativeSelectionClampsAtBothEnds() throws {
		let application = Application()
		application.conversations = [channel("#swift"), channel("#swiftui"), channel("#swiftly")]
		let palette = application.makeModel()
		palette.searchText = "swift"

		#expect(palette.displayedResults.count == 3)
		let first = try #require(palette.displayedResults.first?.id)
		let last = try #require(palette.displayedResults.last?.id)

		palette.selectedResultID = first
		palette.selectRelativeResult(offset: -1)
		#expect(palette.selectedResultID == first)

		palette.selectedResultID = last
		palette.selectRelativeResult(offset: 1)
		#expect(palette.selectedResultID == last)

		palette.selectRelativeResult(offset: -10)
		#expect(palette.selectedResultID == first)
	}

	@Test("Typing selects the best match again, and a refreshed list keeps the row that was reached")
	func selectionFollowsTyping() {
		let application = Application()
		application.commands = [command(.modes, "Topic Modes"), command(.modifyTopic, "Topic")]
		let palette = application.makeModel()
		palette.searchText = "to"
		palette.selectRelativeResult(offset: 1)
		#expect(palette.selectedResult?.title == "Topic")
		palette.reloadResults()
		#expect(palette.selectedResult?.title == "Topic")
		palette.searchText = "top"
		#expect(palette.selectedResult?.title == "Topic Modes")
	}

	@Test("Choosing a row closes the palette, then reports the row and the query")
	func choosingReportsTheRow() {
		let application = Application()
		application.conversations = [channel("#swift")]
		let palette = application.makeModel()
		palette.searchText = "swift"
		var performedAtDismissal: Int?

		palette.choose(nil) { performedAtDismissal = application.performed.count }
		#expect(performedAtDismissal == nil)

		palette.choose(palette.selectedResult) { performedAtDismissal = application.performed.count }
		#expect(performedAtDismissal == 0)
		#expect(application.performed == [.conversation(id: application.conversations[0].uniqueIdentifier)])
		#expect(application.queries == ["swift"])
	}

	@Test("A row that is unavailable, or became so after it was listed, does nothing and leaves the palette open")
	func unavailableRowsAreRefused() {
		let application = Application()
		application.commands = [command(.modifyTopic, "Topic", isEnabled: false)]
		let palette = application.makeModel()
		palette.searchText = "topic"
		var dismissals = 0

		#expect(palette.selectedResult?.isEnabled == false)
		palette.choose(palette.selectedResult) { dismissals += 1 }

		application.commands = [command(.modifyTopic, "Topic")]
		palette.reloadResults()
		let listed = palette.selectedResult
		#expect(listed?.isEnabled == true)
		application.commands = [command(.modifyTopic, "Topic", isEnabled: false)]
		palette.choose(listed) { dismissals += 1 }
		#expect(palette.selectedResult?.isEnabled == false)

		application.commands = []
		palette.choose(listed) { dismissals += 1 }

		#expect(dismissals == 0)
		#expect(application.performed.isEmpty)
	}

	@Test("The same channel offered twice is only a row once")
	func duplicateChannelsAreAdmittedOnce() {
		let repeated = channel("#swift")
		let application = Application()
		application.conversations = [repeated, repeated]
		let palette = application.makeModel()
		palette.searchText = "swift"

		#expect(palette.displayedResults.count == 1)
	}
}
