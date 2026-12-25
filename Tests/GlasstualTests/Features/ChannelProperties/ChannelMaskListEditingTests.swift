// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Changing an entry: the new one is added before the old one goes.
@MainActor
@Suite("Channel access list editing")
struct ChannelMaskListEditingTests: ChannelMaskListFixture {
	/// A loaded list holding `old!*@*`, with the edit to `new!*@*` submitted.
	private func submitEdit(channelName: String) throws -> (TestServerSession, ChannelMaskListSession) {
		let (session, list) = try makeList(modes: "o", channelName: channelName)
		reply([("old!*@*", "alice")], to: list)
		list.model.selection = Set(list.model.entries.map(\.id))
		list.beginEditingSelectedEntry()
		#expect(list.model.editingMask == "old!*@*")
		#expect(list.model.draft == "old!*@*")
		list.model.draft = "new!*@*"
		list.submitDraft()
		return (session, list)
	}

	@Test("Editing adds the new entry first and removes the old one once the list shows it")
	func editingAddsThenRemoves() throws {
		let (session, list) = try submitEdit(channelName: "#edit")
		defer { list.close() }
		#expect(sentModeLines(session).count == 1)
		#expect(sentModeLines(session).last?.hasSuffix("+b new!*@*") == true)
		#expect(list.model.editingMask == nil)

		list.refreshAfterChange()
		reply([("old!*@*", "alice"), ("NEW!*@*", "local")], to: list)

		#expect(sentModeLines(session).last?.hasSuffix("-b old!*@*") == true)
		#expect(list.model.issue == nil)
	}

	@Test("A new entry the server rewrote still replaces the old one")
	func rewrittenEntryReplacesTheOld() throws {
		let (session, list) = try submitEdit(channelName: "#rewritten")
		defer { list.close() }

		list.refreshAfterChange()
		reply([("old!*@*", "alice"), ("new!*@*.cut", "local!ident@host")], to: list)

		#expect(sentModeLines(session).last?.hasSuffix("-b old!*@*") == true)
	}

	@Test("An entry another operator added meanwhile does not stand in for the new one")
	func anotherOperatorsEntryIsNotTheReplacement() throws {
		let (session, list) = try submitEdit(channelName: "#busy")
		defer { list.close() }

		list.refreshAfterChange()
		reply([("old!*@*", "alice"), ("other!*@*", "bob!ident@host")], to: list)

		#expect(sentModeLines(session).contains { $0.contains("-b") } == false)
		#expect(list.model.issue == .notAdded)
	}

	@Test("A new entry the server ignored leaves the old one and returns the edit to the field")
	func ignoredEditKeepsTheOldEntry() throws {
		let (session, list) = try submitEdit(channelName: "#ignored")
		defer { list.close() }

		list.refreshAfterChange()
		reply([("old!*@*", "alice")], to: list)

		#expect(sentModeLines(session).contains { $0.contains("-b") } == false)
		#expect(list.model.issue == .notAdded)
		#expect(list.model.editingMask == "old!*@*")
		#expect(list.model.draft == "new!*@*")
	}

	@Test("A refused edit leaves the old entry and returns the edit to the field")
	func refusedEditKeepsTheOldEntry() throws {
		let (session, list) = try submitEdit(channelName: "#full")
		defer { list.close() }

		#expect(list.receiveRefusal(
			session: session, channelName: "#full", numeric: ChannelMaskListRefusal.banListFull, text: "Full"
		))
		list.refreshAfterChange()
		reply([("old!*@*", "alice")], to: list)

		#expect(sentModeLines(session).contains { $0.contains("-b") } == false)
		#expect(list.model.issue == .listFull)
		#expect(list.model.draft == "new!*@*")
	}

	@Test("A list asked for before the edit does not decide it")
	func earlierReplyDoesNotDecideTheEdit() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#early")
		defer { list.close() }
		reply([("old!*@*", "alice")], to: list)
		list.model.selection = Set(list.model.entries.map(\.id))
		list.beginEditingSelectedEntry()
		list.updateList()
		list.model.draft = "new!*@*"
		list.submitDraft()
		list.refreshAfterChange()

		reply([("old!*@*", "alice")], to: list)
		#expect(list.model.issue == nil)

		reply([("old!*@*", "alice"), ("new!*@*", "local")], to: list)
		#expect(sentModeLines(session).last?.hasSuffix("-b old!*@*") == true)
	}

	@Test("Spellings the server's casemapping treats as one are a duplicate")
	func duplicateByCasemapping() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#mapping")
		reply([("nick[a]!*@*", "alice")], to: list)
		list.model.draft = "NICK{A}"

		list.submitDraft()

		#expect(list.model.issue == .duplicate)
		#expect(sentModeLines(session).isEmpty)
	}

	@Test("Submitting an edit that changes nothing sends nothing")
	func unchangedEditSendsNothing() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#same")
		list.receiveEntry(mask: "same!*@*", setBy: "alice", creationDate: nil)
		list.model.selection = Set(list.model.entries.map(\.id))
		list.beginEditingSelectedEntry()

		list.submitDraft()

		#expect(sentModeLines(session).isEmpty)
		#expect(list.model.editingMask == nil)
	}
}
