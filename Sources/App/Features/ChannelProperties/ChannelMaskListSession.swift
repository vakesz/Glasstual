// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Combine
import Foundation
import Observation

/** One channel access list -- bans, ban exceptions, invite exceptions or
 quiets -- while the access-list window shows it.

 The session owns the table's model, asks the server for the list, and sends the
 mode changes the user makes as they are made. Replies are matched to it by
 connection, channel and mode letter; see ``matches(session:channelName:modeSymbol:)``. */
@MainActor
@Observable
final class ChannelMaskListSession: ChannelScoped {
	let session: ServerSession
	let channel: Conversation
	let maskKind: ChannelMaskKind
	let sessionId: String?
	let channelId: String?

	let model = ChannelMaskListModel()

	/** An edited entry on its way to replacing another.

	 The new mask is added first and the old one removed only once the list shows
	 the new one, so a mask the server refuses never costs the one it was meant
	 to replace. */
	private struct Replacement {
		let oldMask: String
		let newMask: String
		/// The masks the list held before, to recognise a new mask the server
		/// rewrote. `nil` when the list was not complete, because then an entry
		/// that was not on screen need not be a new one.
		let masksBefore: Set<String>?
	}

	@ObservationIgnored private var replacements: [Replacement] = []

	/// Whether a change was sent that no complete list has followed yet. A
	/// refusal that arrives in between is about that change.
	@ObservationIgnored private var changeAwaitsReply = false

	/// Requests sent and not answered by an end of list. A change is judged by
	/// the last of them: an earlier one was asked for before the change.
	@ObservationIgnored private var unansweredRequests = 0

	/// The refresh that follows a change, so a run of changes asks once.
	@ObservationIgnored private var pendingRefresh: Task<Void, Never>?
	/// How long a change waits for the server to apply it before the list is
	/// asked for again.
	static let refreshDelay: Duration = .milliseconds(600)

	/** How long the server may stay silent before the list counts as failed.

	 Not every refusal has a numeric this list can recognise, and a connection
	 can go quiet without closing. The limit counts from the last row, so a long
	 list is never cut off. */
	@ObservationIgnored private let replyTimeout: TimeInterval
	@ObservationIgnored private let clock: TimerClock
	@ObservationIgnored private lazy var replyWatchdog = SessionTimer(clock: clock) { [weak self] _ in
		self?.fail(.serverDidNotAnswer)
	}

	@ObservationIgnored private var connectionObservation: Task<Void, Never>?

	init?(
		maskKind: ChannelMaskKind,
		in channel: Conversation,
		replyTimeout: TimeInterval = 60,
		clock: TimerClock = .continuous
	) {
		guard Self.channel(channel, supportsMaskKind: maskKind),
		      let session = channel.associatedSession
		else { return nil }

		self.maskKind = maskKind
		self.session = session
		self.replyTimeout = replyTimeout
		self.clock = clock
		sessionId = session.uniqueIdentifier
		self.channel = channel
		channelId = channel.uniqueIdentifier

		/* The limit is whatever the server advertised in ISUPPORT, so it is
		 saturated rather than trusted to fit. */
		model.maximumEntries = modeSymbol
			.map { Int(clamping: session.supportInfo.maximumListEntries(forModeSymbol: $0)) } ?? 0
		observeConnection()
	}

	isolated deinit {
		close()
	}

	/// What the window is titled and the table is headed with.
	var heading: String {
		maskKind.heading(channelName: channel.name)
	}

	/** Whether a reply `session` sent for `channelName` under `modeSymbol` is
	 this list's.

	 The seam that carries these entries is shared with the transcript and is one
	 object for every connection, so a window open on another channel -- or on
	 another connection's `#channel` of the same name, or on the bans of a channel
	 whose invite list is also open -- would otherwise take entries that are not
	 its own. The channel name is compared under the server's casemapping,
	 because that is the only authority on whether two spellings name one
	 channel. */
	func matches(session: ServerSession, channelName: String, modeSymbol symbol: String) -> Bool {
		guard let modeSymbol, symbol == modeSymbol.description else {
			return false
		}
		return isChannel(channelName, on: session)
	}

	private func isChannel(_ channelName: String, on session: ServerSession) -> Bool {
		session === self.session && casefold(channelName) == casefold(channel.name)
	}

	private func casefold(_ text: String) -> String {
		session.supportInfo.casefoldString(text)
	}

	// MARK: - The reply

	/// Takes one entry from the server's reply. The first one replaces the rows
	/// of the reply before it.
	func receiveEntry(mask entryMask: String, setBy entryAuthor: String?, creationDate: Date?) {
		switch model.request {
		case .loading(rowsArrived: true), .failed(_, rowsArrived: true):
			break
		case .loading(rowsArrived: false), .failed(_, rowsArrived: false), .loaded:
			model.clear()
		}
		model.request = .loading(rowsArrived: true)
		replyWatchdog.start(replyTimeout)

		var entry = ChannelMaskListEntry()
		entry.entryMask = entryMask
		entry.entryMaskDescription = session.supportInfo.descriptionForExtendedBanMask(entryMask)
		entry.entryAuthor = entryAuthor ?? ApplicationStrings.unknownValue
		entry.entryCreationDate = creationDate
		model.add(entry)
	}

	/// The server has sent the end of the list. A reply that had no rows means
	/// the list is empty, unless the server had refused to show it.
	func finishReceiving() {
		replyWatchdog.stop()
		unansweredRequests = max(0, unansweredRequests - 1)
		switch model.request {
		case .failed(.listingRefused, rowsArrived: false):
			return
		case .loading(rowsArrived: false), .failed(_, rowsArrived: false):
			model.clear()
		case .loading(rowsArrived: true), .failed(_, rowsArrived: true), .loaded:
			break
		}
		model.request = .loaded

		guard pendingRefresh == nil, unansweredRequests == 0 else { return }
		changeAwaitsReply = false
		finishReplacements()
	}

	/// Asks the server for the list again. The rows already up stay up until the
	/// new reply's first entry arrives, so the table is never a mix of two
	/// replies and never briefly empty either.
	func updateList() {
		guard session.isLoggedIn else {
			fail(.connectionClosed)
			return
		}
		guard let modeSymbol else { return }
		model.request = .loading(rowsArrived: false)
		unansweredRequests += 1
		replyWatchdog.start(replyTimeout)
		/* `MODE #channel +b` with no mask is the request for the list. */
		session.sendModes([ModeChangeGroup(symbols: "+\(modeSymbol)")], inChannelNamed: channel.name)
	}

	/// The reply is not coming, or not all of it. What arrived stays on screen.
	private func fail(_ issue: ChannelMaskListIssue) {
		replyWatchdog.stop()
		unansweredRequests = 0
		changeAwaitsReply = false
		model.request = .failed(issue, rowsArrived: model.request == .loading(rowsArrived: true))
	}

	/** Neither a list nor a change outlives the registration it was asked on.

	 The initial value is read too: the observation starts when its task first
	 runs, which can be after a logout in the same turn as the request. */
	private func observeConnection() {
		let observedSession = session
		connectionObservation = Task { [weak self] in
			for await isLoggedIn in observedSession.publisher(for: \.isLoggedIn, options: [.initial, .new]).bufferedValues {
				guard let self, !Task.isCancelled else { return }
				if isLoggedIn == false {
					connectionDidClose()
				}
			}
		}
	}

	private func connectionDidClose() {
		cancelPendingRefresh()
		replacements = []
		changeAwaitsReply = false
		if model.isRefreshing {
			fail(.connectionClosed)
		}
	}

	/// Stops everything still under way, for a window that is going away.
	func close() {
		cancelPendingRefresh()
		replyWatchdog.stop()
		connectionObservation?.cancel()
		connectionObservation = nil
		replacements = []
	}

	// MARK: - Changes

	/// Whether the user may change this list: an operator or half-operator of a
	/// channel they are in, on a server that still advertises the list. Read
	/// afresh each time, because privileges change while the window is open.
	/// The server stays the final authority and its refusal is shown inline.
	var canEdit: Bool {
		modeSymbol != nil
			&& ChannelActionPermissions(channel: channel, session: session).canChangeModes
	}

	/// Removes the selected entries. The rows stay until the refresh that
	/// follows shows what the server actually did.
	func removeSelectedEntries() {
		let masks = model.selectedMasks
		guard canEdit, masks.isEmpty == false else { return }

		model.issue = nil
		sendChange(masks, isSet: false)
	}

	/// Loads the selected entry into the field, so submitting replaces it.
	func beginEditingSelectedEntry() {
		guard canEdit, model.selection.count == 1, let mask = model.selectedMasks.first else { return }
		model.issue = nil
		model.editingMask = mask
		model.draft = mask
	}

	func cancelEditing() {
		model.editingMask = nil
		model.draft = ""
		model.issue = nil
	}

	/// Adds the draft, or replaces the entry being edited with it.
	func submitDraft() {
		guard canEdit else { return }

		/* Compared as it is on screen: an entry the server holds need not be
		 spelled the way the field would spell it. */
		if let editingMask = model.editingMask,
		   model.draft.trimmingCharacters(in: .whitespacesAndNewlines) == editingMask
		{
			cancelEditing()
			return
		}

		let mask: String
		switch MaskNormalizer.normalize(model.draft, extendedBans: session.supportInfo.extendedBanSyntax) {
		case let .success(normalized):
			mask = normalized
		case let .failure(rejection):
			model.issue = .invalid(rejection)
			return
		}

		let masks = Set(model.entries.map { casefold($0.entryMask) })
		if let editingMask = model.editingMask, casefold(mask) == casefold(editingMask) {
			cancelEditing()
			return
		}
		guard masks.contains(casefold(mask)) == false else {
			model.issue = .duplicate
			return
		}

		if let editingMask = model.editingMask {
			replacements.append(Replacement(
				oldMask: editingMask,
				newMask: mask,
				masksBefore: model.request == .loaded && model.discardedEntryCount == 0 ? masks : nil
			))
		}
		cancelEditing()
		sendChange([mask], isSet: true)
	}

	private func sendChange(_ masks: [String], isSet: Bool) {
		guard let modeSymbol else { return }
		changeAwaitsReply = true
		session.sendModes(
			session.compileListOfModeChanges(
				forModeSymbol: modeSymbol.description, modeIsSet: isSet, modeParameters: masks
			),
			inChannelNamed: channel.name
		)
		scheduleRefresh()
	}

	/// Removes the entries whose replacements the list now shows, and hands the
	/// others back to the field.
	private func finishReplacements() {
		guard replacements.isEmpty == false else { return }
		let finished = replacements
		replacements = []

		var replaced: [String] = []
		for replacement in finished {
			if wasAdded(replacement) {
				replaced.append(replacement.oldMask)
			} else {
				restore(replacement)
				model.issue = .notAdded
			}
		}
		let present = Set(model.entries.map { casefold($0.entryMask) })
		replaced.removeAll { present.contains(casefold($0)) == false }
		if replaced.isEmpty == false {
			sendChange(replaced, isSet: false)
		}
	}

	/** Whether the list holds the new mask, as it was sent or as the server
	 rewrote it. A rewritten one is an entry that was not there before, and not
	 one another operator is named as the author of. */
	private func wasAdded(_ replacement: Replacement) -> Bool {
		let mask = casefold(replacement.newMask)
		return model.entries.contains { entry in
			let present = casefold(entry.entryMask)
			if present == mask {
				return true
			}
			guard let before = replacement.masksBefore, before.contains(present) == false else { return false }
			let author = entry.entryAuthor.prefix { $0 != "!" }
			return entry.entryAuthor == ApplicationStrings.unknownValue
				|| casefold(String(author)) == casefold(session.userNickname)
		}
	}

	/// Puts an edit that failed back in the field, unless something else has
	/// been typed there since.
	private func restore(_ replacement: Replacement) {
		guard model.draft.isEmpty, model.editingMask == nil else { return }
		model.editingMask = replacement.oldMask
		model.draft = replacement.newMask
	}

	/** Takes the server's refusal of a change this list made.

	 Only the numerics a `MODE` on a list can draw reach this, and one for
	 another channel is not this window's. `ERR_CHANOPRIVSNEEDED` also answers a
	 kick or a topic change, so a refusal counts as the list's only while a
	 change is unanswered. One that arrives while the list is loading ends the
	 wait for it, and still prints in the transcript.

	 Called with the reply's raw numeric because the protocol layer has no case
	 for these. Answers whether the window took the refusal. */
	func receiveRefusal(
		session: ServerSession,
		channelName: String,
		numeric: UInt,
		text: String
	) -> Bool {
		guard isChannel(channelName, on: session) else { return false }
		guard changeAwaitsReply else {
			if model.isRefreshing, unansweredRequests > 0 {
				fail(.listingRefused)
			}
			return false
		}

		/* Which change was refused is not said, so none of the old entries is
		 removed: at worst both masks stay on the list. */
		if let replacement = replacements.first {
			restore(replacement)
		}
		replacements = []
		model.issue = switch numeric {
		case ChannelMaskListRefusal.chanOpPrivsNeeded: .notOperator
		case ChannelMaskListRefusal.banListFull: .listFull
		default: .rejected(text)
		}
		/* The change did not happen, so what the table shows is still right, but
		 a refresh is cheap and drops any row another operator already changed. */
		scheduleRefresh()

		return true
	}

	/// Asks for the list again once the server has had time to apply a change.
	/// A newer change replaces the wait rather than adding a second request.
	private func scheduleRefresh() {
		pendingRefresh?.cancel()
		pendingRefresh = Task { [weak self] in
			try? await Task.sleep(for: Self.refreshDelay)
			guard Task.isCancelled == false else { return }
			self?.refreshAfterChange()
		}
	}

	/// The refresh a change scheduled.
	func refreshAfterChange() {
		cancelPendingRefresh()
		updateList()
	}

	private func cancelPendingRefresh() {
		pendingRefresh?.cancel()
		pendingRefresh = nil
	}

	static func channel(
		_ channel: Conversation,
		supportsMaskKind maskKind: ChannelMaskKind
	) -> Bool {
		guard let session = channel.associatedSession else {
			return false
		}

		return session.supportInfo.isListSupported(maskKind.supportListKind)
	}

	/** The mode letter this list is kept under.

	 `nil` once the server stops advertising the list: a `-` token withdraws one
	 mid-session and a reconnect resets ISUPPORT wholesale, either of which can
	 happen while the window is open. There is no mode to name then, so nothing
	 asks the session to change one. */
	var modeSymbol: ChannelModeSymbol? {
		session.supportInfo.modeSymbol(forList: maskKind.supportListKind)
			.flatMap(ChannelModeSymbol.init)
	}
}
