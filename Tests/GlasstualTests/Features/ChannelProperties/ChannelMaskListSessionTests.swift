// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Channel access list")
struct ChannelMaskListSessionTests {
	private func entry(mask: String, author: String, created: Date?) -> ChannelMaskListEntry {
		var entry = ChannelMaskListEntry()
		entry.entryMask = mask
		entry.entryAuthor = author
		entry.entryCreationDate = created
		return entry
	}

	/// `MAXLIST` is whatever the server put in `ISUPPORT`, and a limit that
	/// did not fit an `Int` used to end the process while opening the list.
	@Test("A ban limit too large for the list is saturated rather than fatal")
	func oversizedListLimitIsSaturated() throws {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData(
			"CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+ MAXLIST=b:18446744073709551615"
		)
		let channel = try #require(session.findConversationOrCreate("#limits"))
		channel.activate()

		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))

		#expect(list.model.maximumEntries == .max)
	}

	/** The list is a window now, and a window that is open across a refresh has
	 to show one reply at a time: the rows the previous one left are held until
	 the next reply starts arriving, so a refresh never blanks the table before
	 the new list lands. */
	@Test("A reply arriving after the last one finished replaces the rows")
	func aNewReplyReplacesTheRows() throws {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")
		let channel = try #require(session.findConversationOrCreate("#refresh"))
		channel.activate()
		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))

		list.receiveEntry(mask: "*!*@first.example", setBy: "alice", creationDate: nil)
		list.finishReceiving()
		#expect(list.model.isRefreshing == false)

		list.receiveEntry(mask: "*!*@second.example", setBy: "bob", creationDate: nil)

		#expect(list.model.entries.map(\.entryMask) == ["*!*@second.example"])
		#expect(list.model.isRefreshing)
	}

	/// A joined channel on a server that advertises the ban list, with the local
	/// user holding `modes`.
	private func makeList(
		modes: String,
		channelName: String,
		kind: ChannelMaskKind = .ban
	) throws -> (TestServerSession, ChannelMaskListSession) {
		let session = TestServerSession()
		session.userNickname = "local"
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+ EXCEPTS=e")
		let channel = try #require(session.findConversationOrCreate(channelName))
		channel.activate()
		var member = Member(user: session.findUserOrCreate(session.userNickname), prefixes: session.currentUserPrefixes)
		member.modes = ChannelModeSymbolSet(letters: modes)
		channel.addMember(member)
		return try (session, #require(ChannelMaskListSession(maskKind: kind, in: channel)))
	}

	private func sentModeLines(_ session: TestServerSession) -> [String] {
		session.sentLines.compactMap { $0 as? String }.filter { $0.hasPrefix("MODE ") }
	}

	/** Removing entries used to close the sheet, so removing two meant opening
	 the list twice. The window sends the removal and stays open, and keeps the
	 rows until the refresh that follows shows what the server did. */
	@Test("Removing the selected masks sends the change and keeps the rows for the refresh")
	func removingSelectedMasksKeepsTheRows() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#removal")
		list.receiveEntry(mask: "*!*@kept.example", setBy: "alice", creationDate: nil)
		list.receiveEntry(mask: "*!*@gone.example", setBy: "bob", creationDate: nil)
		let doomed = try #require(list.model.entries.first { $0.entryMask == "*!*@gone.example" })
		list.model.selection = [doomed.id]

		list.removeSelectedEntries()

		#expect(sentModeLines(session).contains { $0.contains("-b") && $0.hasSuffix("*!*@gone.example") })
		#expect(list.model.entries.count == 2)
		list.close()
	}

	@Test("Someone who is not an operator cannot change the list")
	func nonOperatorCannotChange() throws {
		let (session, list) = try makeList(modes: "v", channelName: "#plain")
		list.model.draft = "nick"

		list.submitDraft()

		#expect(list.canEdit == false)
		#expect(sentModeLines(session).isEmpty)
	}

	@Test("A half-operator can change the list on a server that advertises half-operators")
	func halfOperatorCanChange() throws {
		let session = TestServerSession()
		session.userNickname = "local"
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ohv)@%+")
		let channel = try #require(session.findConversationOrCreate("#half"))
		channel.activate()
		var member = Member(user: session.findUserOrCreate(session.userNickname), prefixes: session.currentUserPrefixes)
		member.modes = ChannelModeSymbolSet(letters: "h")
		channel.addMember(member)
		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))

		#expect(list.canEdit)
	}

	@Test("Adding a bare nickname sends a ban on its expanded mask and clears the field")
	func addingSendsTheExpandedMask() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#add")
		list.model.draft = "troll"

		list.submitDraft()

		#expect(sentModeLines(session).contains { $0.contains("+b") && $0.hasSuffix("troll!*@*") })
		#expect(list.model.draft.isEmpty)
		#expect(list.model.issue == nil)
		list.close()
	}

	@Test("The list's own letter is used for exceptions")
	func addingUsesTheListLetter() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#exceptions", kind: .banException)
		list.model.draft = "friend!*@trusted.example"

		list.submitDraft()

		#expect(sentModeLines(session).contains { $0.contains("+e") && $0.hasSuffix("friend!*@trusted.example") })
		list.close()
	}

	@Test("An entry already in the list is refused without sending anything")
	func duplicateIsRefused() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#dupes")
		list.receiveEntry(mask: "troll!*@*", setBy: "alice", creationDate: nil)
		list.model.draft = "TROLL"

		list.submitDraft()

		#expect(list.model.issue == .duplicate)
		#expect(sentModeLines(session).isEmpty)
	}

	@Test("An empty or malformed draft sets an issue and sends nothing")
	func invalidDraftIsRefused() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#invalid")
		list.model.draft = "two words"

		list.submitDraft()

		#expect(list.model.issue == .invalid(.containsWhitespace))
		#expect(sentModeLines(session).isEmpty)
	}

	/// Delivers a whole reply holding `masks`.
	private func reply(_ masks: [(mask: String, author: String?)], to list: ChannelMaskListSession) {
		for entry in masks {
			list.receiveEntry(mask: entry.mask, setBy: entry.author, creationDate: nil)
		}
		list.finishReceiving()
	}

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

	@Test("A refusal is the list's until a whole list has followed the change")
	func refusalAfterTheRefreshStarted() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#late")
		defer { list.close() }
		func refuse() -> Bool {
			list.receiveRefusal(
				session: session, channelName: "#late", numeric: ChannelMaskListRefusal.chanOpPrivsNeeded, text: ""
			)
		}
		list.model.draft = "troll"
		list.submitDraft()
		list.refreshAfterChange()

		#expect(refuse())
		#expect(list.model.issue == .notOperator)

		list.refreshAfterChange()
		list.finishReceiving()
		list.finishReceiving()
		#expect(refuse() == false)
	}

	@Test("A refused listing ends the wait and still prints in the transcript")
	func refusedListingFails() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#hidden", kind: .banException)
		defer { list.close() }
		list.updateList()

		#expect(list.receiveRefusal(
			session: session, channelName: "#hidden", numeric: ChannelMaskListRefusal.chanOpPrivsNeeded, text: ""
		) == false)

		#expect(list.model.isRefreshing == false)
		#expect(list.model.shownIssue == .listingRefused)
	}

	@Test("Silence fails the list, each row extends the wait, and a late reply still fills it")
	func silenceFailsTheList() async throws {
		let clock = ManualTimerClock()
		defer { clock.finish() }
		let (_, seed) = try makeList(modes: "o", channelName: "#silent")
		seed.close()
		let list = try #require(ChannelMaskListSession(
			maskKind: .ban, in: seed.channel, replyTimeout: 60, clock: clock.timerClock
		))
		defer { list.close() }
		list.updateList()

		await clock.advance(by: 40)
		list.receiveEntry(mask: "a!*@*", setBy: nil, creationDate: nil)
		await clock.advance(by: 40)
		#expect(list.model.isRefreshing)

		await clock.advance(by: 20)
		#expect(list.model.shownIssue == .serverDidNotAnswer)
		#expect(list.model.isRefreshing == false)

		list.receiveEntry(mask: "b!*@*", setBy: nil, creationDate: nil)
		list.finishReceiving()
		#expect(Set(list.model.entries.map(\.entryMask)) == ["a!*@*", "b!*@*"])
		#expect(list.model.request == .loaded)
	}

	@Test("A connection that closes ends the wait")
	func disconnectingFailsTheList() async throws {
		let (session, list) = try makeList(modes: "o", channelName: "#gone")
		defer { list.close() }
		list.updateList()

		session.isLoggedIn = false
		for await refreshing in Observations({ list.model.isRefreshing }) where refreshing == false {
			break
		}

		#expect(list.model.shownIssue == .connectionClosed)
	}

	@Test("Opening the window asks for the list once")
	func openingRequestsTheList() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#open")
		list.close()
		let window = ChannelMaskListWindow(scenes: ApplicationScenes())
		defer { window.didClose() }

		window.open(maskKind: .ban, in: list.channel)

		#expect(sentModeLines(session).count == 1)
		#expect(sentModeLines(session).first?.hasSuffix("+b") == true)
		#expect(window.current?.model.isRefreshing == true)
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

	@Test("A refusal after a change becomes an inline issue, and one with no change waiting is left alone")
	func refusalsAreShownInline() throws {
		let (session, list) = try makeList(modes: "o", channelName: "#refused")
		let unrelated = list.receiveRefusal(
			session: session,
			channelName: "#refused",
			numeric: ChannelMaskListRefusal.chanOpPrivsNeeded,
			text: "You're not channel operator"
		)
		#expect(unrelated == false)

		list.model.draft = "troll"
		list.submitDraft()

		#expect(list.receiveRefusal(
			session: session,
			channelName: "#REFUSED",
			numeric: ChannelMaskListRefusal.chanOpPrivsNeeded,
			text: "You're not channel operator"
		))
		#expect(list.model.issue == .notOperator)

		#expect(list.receiveRefusal(
			session: session,
			channelName: "#refused",
			numeric: ChannelMaskListRefusal.banListFull,
			text: "Channel list is full"
		))
		#expect(list.model.issue == .listFull)
		#expect(list.receiveRefusal(
			session: session,
			channelName: "#elsewhere",
			numeric: ChannelMaskListRefusal.banListFull,
			text: "Channel list is full"
		) == false)
		list.close()
	}

	/** A server can withdraw an ISUPPORT token mid-session with a `-` prefixed
	 one, and a reconnect resets the set wholesale — either can happen while the
	 window is open. The session names no mode then, and asking the session to
	 change one compiles to nothing rather than ending the process. */
	@Test("A list mode the server stops advertising leaves the session with no symbol")
	func withdrawnListModeLeavesNoSymbol() throws {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+ EXCEPTS=e")
		let channel = try #require(session.findConversationOrCreate("#withdrawn"))
		channel.activate()
		let list = try #require(ChannelMaskListSession(maskKind: .banException, in: channel))

		#expect(list.modeSymbol?.description == "e")

		session.supportInfo.processConfigurationData("-EXCEPTS")

		#expect(list.modeSymbol == nil)

		let changes = session.compileListOfModeChanges(
			forModeSymbol: list.modeSymbol?.description ?? "",
			modeIsSet: false,
			modeParameters: ["*!*@example.test"]
		)

		#expect(changes.isEmpty)
		#expect(list.matches(session: session, channelName: "#withdrawn", modeSymbol: "e") == false)
	}

	@Test("The native table starts with the newest entry first")
	func newestEntryIsFirst() {
		let model = ChannelMaskListModel()
		let older = entry(mask: "*!*@old.example", author: "alice", created: Date(timeIntervalSince1970: 100))
		let newer = entry(mask: "*!*@new.example", author: "bob", created: Date(timeIntervalSince1970: 200))

		model.add(older)
		model.add(newer)

		#expect(model.entries.map(\.entryMask) == ["*!*@new.example", "*!*@old.example"])
	}

	/** Each arriving entry used to re-sort the whole list, which was quadratic
	 over a reply of up to twenty thousand lines. Inserting in place has to give
	 the same order the sort did, ties included. */
	@Test("Entries arriving out of order land where a full sort would put them")
	func arrivingEntriesAreInsertedInSortedOrder() {
		let model = ChannelMaskListModel()
		model.sortOrder = [
			ChannelMaskListComparator(field: .author, order: .forward),
			ChannelMaskListComparator(field: .creationDate, order: .reverse),
		]
		let arrivals = [
			entry(mask: "a", author: "carol", created: Date(timeIntervalSince1970: 10)),
			entry(mask: "b", author: "alice", created: Date(timeIntervalSince1970: 30)),
			entry(mask: "c", author: "bob", created: nil),
			entry(mask: "d", author: "alice", created: Date(timeIntervalSince1970: 50)),
			entry(mask: "e", author: "bob", created: nil),
			entry(mask: "f", author: "Alice", created: Date(timeIntervalSince1970: 40)),
		]

		for arrival in arrivals {
			model.add(arrival)
		}

		#expect(model.entries.map(\.entryMask) == ["d", "f", "b", "c", "e", "a"])
		#expect(model.entries == arrivals.sorted(using: model.sortOrder))
	}

	@Test("The selected masks follow the visible table order")
	func selectedMasksFollowVisibleOrder() {
		let model = ChannelMaskListModel()
		let first = entry(mask: "*!*@one.example", author: "alice", created: nil)
		let second = entry(mask: "*!*@two.example", author: "bob", created: nil)
		model.entries = [first, second]
		model.selection = [first.id, second.id]

		#expect(model.selectedMasks == ["*!*@one.example", "*!*@two.example"])
	}

	/** A list nobody has pruned in years is longer than the window will hold,
	 and the count above the table used to read as the whole of it: `20,000 of
	 20,000 entries` for a list the server was still sending. What was dropped
	 was counted and never said. */
	@Test("A list cut at the cap says so instead of claiming to be complete")
	func aTruncatedListSaysSo() {
		let model = ChannelMaskListModel()
		model.maximumEntries = 50000

		/* Assigned rather than added one at a time: `add` sorts on every row, and
		 the point here is what the model says once it is full, not how it got
		 there. */
		model.entries = (0 ..< ChannelMaskListModel.maximumRetainedEntries).map {
			entry(mask: "*!*@host\($0).example", author: "alice", created: nil)
		}

		for index in 0 ..< 3 {
			model.add(entry(mask: "*!*@overflow\(index).example", author: "alice", created: nil))
		}

		#expect(model.entries.count == ChannelMaskListModel.maximumRetainedEntries)
		#expect(model.discardedEntryCount == 3)
		#expect(model.truncationNotice != nil)
		// Naming the server's MAXLIST here would read as the list being all of it.
		#expect(model.entryCountDescription.contains(50000.formatted(.number)) == false)
	}

	/// Nothing was dropped, so nothing warns about it and the count is the
	/// comparison against `MAXLIST` it has always been.
	@Test("A list inside the cap carries no truncation notice")
	func anUntruncatedListCarriesNoNotice() {
		let model = ChannelMaskListModel()
		model.maximumEntries = 100
		model.add(entry(mask: "*!*@example", author: "alice", created: nil))

		#expect(model.discardedEntryCount == 0)
		#expect(model.truncationNotice == nil)
		#expect(model.entryCountDescription == "1 of 100 entries")
	}

	/** Asking for the list again used to blank the table and only then send the
	 request, which left the window empty for the round trip -- the very thing
	 holding the rows across a reply was meant to prevent. The rows stay up
	 until the first entry of the new reply arrives. */
	@Test("A refresh keeps the rows up until the new reply starts arriving")
	func refreshingKeepsTheRowsUntilTheReplyStarts() throws {
		let session = TestServerSession()
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")
		let channel = try #require(session.findConversationOrCreate("#hold"))
		channel.activate()
		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))
		list.receiveEntry(mask: "*!*@first.example", setBy: "alice", creationDate: nil)
		list.finishReceiving()

		list.updateList()

		#expect(list.model.entries.map(\.entryMask) == ["*!*@first.example"])
		#expect(list.model.isRefreshing)

		list.receiveEntry(mask: "*!*@second.example", setBy: "bob", creationDate: nil)

		#expect(list.model.entries.map(\.entryMask) == ["*!*@second.example"])
	}

	@Test("An empty refresh removes the previous reply's rows and selection")
	func emptyRefreshReplacesPreviousReply() throws {
		let session = TestServerSession()
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")
		let channel = try #require(session.findConversationOrCreate("#empty"))
		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))
		list.receiveEntry(mask: "*!*@old.example", setBy: "alice", creationDate: nil)
		list.finishReceiving()
		list.model.selection = Set(list.model.entries.map(\.id))
		// A duplicate completion must not erase a completed, nonempty reply.
		list.finishReceiving()
		#expect(list.model.entries.count == 1)

		list.updateList()
		#expect(list.model.entries.count == 1)
		list.finishReceiving()

		#expect(list.model.entries.isEmpty)
		#expect(list.model.selection.isEmpty)
		#expect(list.model.isRefreshing == false)
	}

	/** The reply reaches the window through a seam it shares with the transcript
	 and used to carry nothing but the mask, so whichever list was current took
	 it: a window open on `#one`'s bans filled with `#two`'s. The channel and the
	 mode letter travel with the entry now, and a list takes only its own. */
	@Test("A list ignores entries for another channel or another of its modes")
	func entriesForAnotherListAreIgnored() throws {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+ EXCEPTS=e")
		let channel = try #require(session.findConversationOrCreate("#Mine"))
		channel.activate()
		let list = try #require(ChannelMaskListSession(maskKind: .ban, in: channel))

		#expect(list.matches(session: session, channelName: "#Mine", modeSymbol: "b"))
		// RFC 1459 casemapping is what decides whether two spellings are one channel.
		#expect(list.matches(session: session, channelName: "#mine", modeSymbol: "b"))
		#expect(list.matches(session: session, channelName: "#theirs", modeSymbol: "b") == false)
		#expect(list.matches(session: session, channelName: "#Mine", modeSymbol: "e") == false)
		/* The seam is one object for every connection, so another connection's
		 channel of the same name is not this list's either. */
		let otherSession = TestServerSession()
		otherSession.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+")

		#expect(list.matches(session: otherSession, channelName: "#Mine", modeSymbol: "b") == false)
	}
}
