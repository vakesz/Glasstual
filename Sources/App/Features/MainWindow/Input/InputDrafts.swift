// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/// Text typed and not sent, together with what it answers, so that neither
/// comes back without the other.
struct InputDraft {
	var text: NSAttributedString
	var reply: InputReply?
	var edited: Date

	/// The text as input history keeps it. What was written to one person does
	/// not turn into a stored message to everybody there.
	var historyText: NSAttributedString {
		reply?.privateRecipient == nil ? text : text.markedNeverStored()
	}

	/// `addition` on the same line, set apart by a space where one is needed.
	mutating func append(_ addition: NSAttributedString) {
		let joined = NSMutableAttributedString(attributedString: text)
		if let last = joined.string.last, last.isWhitespace == false {
			joined.append(NSAttributedString(
				string: " ", attributes: addition.length > 0 ? addition.attributes(at: 0, effectiveRange: nil) : [:]
			))
		}
		joined.append(addition)
		text = joined
	}
}

/** The unsent text of every conversation: what waits in the ones the reader
 has left, and whose text the message field holds.

 A draft belongs to the conversation it was last edited in. A reply waits there
 until the reader returns, and so does everything else when input history is
 kept per selection. Otherwise text without a reply follows the reader in the
 field, and still counts as the draft of the conversation it came from.

 ``DraftStore`` keeps the drafts for the next launch, except those
 ``DraftEligibility`` refuses. Text it refuses for good is marked, and the mark
 goes wherever the text does: along in the field, into a waiting draft and into
 input history. Only emptying the field ends it. */
@MainActor
final class InputDrafts {
	private enum Storage {
		/// Nothing has been read, so nothing may be written.
		case untouched
		case loading(Task<Void, Never>)
		case ready
		/// The last write has been asked for.
		case finished
	}

	private static let writeInterval: TimeInterval = 2

	private weak var window: MainWindow?
	private let store: DraftStore
	private var storage = Storage.untouched
	private var waiting: [String: InputDraft] = [:]
	/// The conversation the text in the field was last edited in, and when.
	private var fieldOwner: String?
	private var fieldEdited = Date.now
	/// Whether the text in the field is marked as never stored.
	private var fieldIsMarked = false
	/// Set while this object changes the field, which is not the reader editing.
	private var isReplacingField = false
	/// The work given to the store, which runs in the order it was given.
	private var storeWork: Task<Void, Never>?
	private lazy var writeTimer = SessionTimer(clock: clock) { [weak self] _ in self?.write() }
	private let clock: TimerClock
	private let notifications = NotificationSubscriptions()

	init(window: MainWindow, store: DraftStore, clock: TimerClock = .continuous) {
		self.window = window
		self.store = store
		self.clock = clock
		notifications.observeSynchronously(ServerSessionNicknameChanged.self) { [weak self] change in
			self?.nicknameDidChange(change)
		}
	}

	private var field: InputField? {
		window?.inputTextField
	}

	/// What the field holds, or `nil` for an empty one.
	private var fieldDraft: InputDraft? {
		guard let field, field.string.isEmpty == false || field.reply != nil else { return nil }
		return InputDraft(
			text: markedFieldText, reply: field.reply, edited: fieldEdited
		)
	}

	private var markedFieldText: NSAttributedString {
		/* The text view returns its live storage. */
		let text = NSAttributedString(attributedString: field?.attributedStringValue ?? NSAttributedString())
		return fieldIsMarked ? text.markedNeverStored() : text
	}

	/// The text in the field as it is sent or put into input history, with what
	/// has to be remembered about where it was.
	var fieldText: NSAttributedString {
		fieldDraft?.historyText ?? NSAttributedString()
	}

	func waitingDraft(in identifier: String) -> InputDraft? {
		waiting[identifier]
	}

	// MARK: - What the reader does

	/// The reader, or a command they gave, changed the text or what it answers.
	func fieldDidChange() {
		guard isReplacingField == false, let field else { return }
		updateMark(in: field)
		let isEmpty = field.string.isEmpty && field.reply == nil
		fieldOwner = isEmpty ? nil : window?.selectedItem?.uniqueIdentifier
		fieldEdited = .now
		scheduleWrite()
	}

	/// Settles whether the text now in the field is marked. An edit never takes
	/// the mark away; emptying the field and replacing all of its text do.
	private func updateMark(in field: InputField) {
		if field.string.isEmpty || field.isReplacingEntireValue {
			fieldIsMarked = false
		}
		guard field.string.isEmpty == false else { return }
		let isMarked = field.attributedStringValue.isNeverStored
		fieldIsMarked = fieldIsMarked || isMarked
			|| DraftEligibility.mustNeverStore(field.string, reply: field.reply, in: window?.selectedItem)
		/* The text itself carries the mark too, so that Undo brings it back into
		 an emptied field. Text an input method is still composing is left alone. */
		if fieldIsMarked, isMarked == false, field.hasMarkedText() == false {
			field.textStorage?.markNeverStored()
		}
	}

	/** Leaves what the field holds waiting in `identifier`, and empties the field.

	 Without an identifier the text has no conversation to wait in and is dropped. */
	func putAway(in identifier: String?) {
		guard var draft = fieldDraft else { return }
		if let identifier {
			if let earlier = waiting[identifier] {
				let combined = Self.combine(draft, with: earlier)
				draft = combined.draft
				if let displaced = combined.displaced {
					window?.inputHistory.add(displaced.historyText)
				}
			}
			waiting[identifier] = draft
		}
		show(nil)
	}

	/// ``putAway(in:)`` for a reply only: what was meant for one person does not
	/// wait in another conversation. Other text stays in the field.
	func putAwayReply(in identifier: String?) {
		guard field?.reply != nil else { return }
		putAway(in: identifier)
	}

	/** Brings back the draft waiting in `identifier`, if there is one.

	 Text the reader carried in from another conversation gives way to it. It
	 stays reachable with Up, and waits in the conversation it came from. */
	func bringBack(to identifier: String) {
		guard var draft = waiting.removeValue(forKey: identifier) else {
			// Text carried in from another conversation is in this one now.
			if let field {
				updateMark(in: field)
				scheduleWrite()
			}
			return
		}
		if let carried = fieldDraft {
			var displaced: InputDraft? = carried
			if fieldOwner == identifier {
				(draft, displaced) = Self.combine(carried, with: draft)
			} else if let fieldOwner, LocalCommand.inputCarriesSecret(carried.text.string) == false {
				waiting[fieldOwner] = waiting[fieldOwner].map { Self.combine(carried, with: $0).draft } ?? carried
			}
			if let displaced {
				window?.inputHistory.add(displaced.historyText)
			}
		}
		show(draft)
		fieldOwner = identifier
		fieldEdited = draft.edited
	}

	/// Counts the text in the field as `identifier`'s from here on.
	func claimField(for identifier: String?) {
		guard fieldDraft != nil else { return }
		fieldOwner = identifier
		scheduleWrite()
	}

	/** Adds `text` to the draft of a conversation without sending anything.

	 It appears in the field when that conversation is open, and otherwise when
	 the reader next opens it. */
	func append(_ text: String, to identifier: String) {
		guard let field, text.isEmpty == false else { return }
		let addition = NSAttributedString(
			string: text, attributes: [.font: field.preferredFont, .foregroundColor: field.preferredFontColor]
		)
		let isOpen = window?.selectedItem?.uniqueIdentifier == identifier
		var draft = (isOpen ? fieldDraft : waiting[identifier])
			?? InputDraft(text: NSAttributedString(), reply: nil, edited: .now)
		draft.append(addition)
		draft.edited = .now
		if isOpen {
			show(draft)
			fieldOwner = identifier
			fieldEdited = draft.edited
		} else {
			let item = window?.chatSession.findItem(withId: identifier)
			if DraftEligibility.mustNeverStore(draft.text.string, reply: draft.reply, in: item) {
				draft.text = draft.text.markedNeverStored()
			}
			waiting[identifier] = draft
		}
		scheduleWrite()
	}

	/// Takes `text` out of the draft of a conversation, once, if it is still there.
	func remove(_ text: String, from identifier: String) {
		let isOpen = window?.selectedItem?.uniqueIdentifier == identifier
		guard var draft = isOpen ? fieldDraft : waiting[identifier] else { return }
		let range = (draft.text.string as NSString).range(of: text, options: .literal)
		guard range.length > 0 else { return }
		let remaining = NSMutableAttributedString(attributedString: draft.text)
		remaining.deleteCharacters(in: range)
		draft.text = remaining
		draft.edited = .now
		if isOpen {
			show(draft)
			fieldOwner = identifier
			fieldEdited = draft.edited
		} else {
			waiting[identifier] = draft
		}
		scheduleWrite()
	}

	/// A private reply stays with the person when they change their nickname.
	private func nicknameDidChange(_ change: ServerSessionNicknameChanged) {
		let session = change.subject
		let old = session.casefoldNickname(change.oldNickname)
		func followed(_ reply: InputReply?, in item: ChatItem?) -> InputReply? {
			guard case let .privately(recipient, messageIdentifier, excerpt) = reply,
			      item?.associatedSession === session, session.casefoldNickname(recipient) == old
			else { return nil }
			return .privately(to: change.newNickname, messageIdentifier: messageIdentifier, excerpt: excerpt)
		}
		if let field, let reply = followed(field.reply, in: window?.selectedItem) {
			field.reply = reply
		}
		for (identifier, draft) in waiting {
			if let reply = followed(draft.reply, in: window?.chatSession.findItem(withId: identifier)) {
				waiting[identifier]?.reply = reply
			}
		}
	}

	/// Forgets the drafts of conversations that are gone. Text the reader has
	/// carried out of one stays in the field and is nobody's until it is edited.
	func discard(forItems identifiers: [String]) {
		for identifier in identifiers {
			waiting[identifier] = nil
		}
		if let owner = fieldOwner, identifiers.contains(owner) {
			fieldOwner = nil
		}
		scheduleWrite()
	}

	private func show(_ draft: InputDraft?) {
		guard let field else { return }
		isReplacingField = true
		defer { isReplacingField = false }
		field.attributedStringValue = draft?.text ?? NSAttributedString()
		field.reply = draft?.reply
		fieldOwner = nil
		fieldIsMarked = false
		updateMark(in: field)
	}

	/** Two drafts of one conversation as one.

	 Text is joined only when both answer the same thing. Otherwise a private
	 reply could go out in public, so one of them is kept whole, the one with a
	 reply first, and the other is `displaced`. */
	private static func combine(
		_ first: InputDraft, with second: InputDraft
	) -> (draft: InputDraft, displaced: InputDraft?) {
		guard first.reply == second.reply else {
			let keepsFirst = second.reply == nil || (first.reply != nil && first.edited > second.edited)
			return keepsFirst ? (first, second) : (second, first)
		}
		var joined = first
		if second.text.length > 0 {
			joined.append(second.text)
		}
		joined.edited = max(first.edited, second.edited)
		return (joined, nil)
	}

	// MARK: - Keeping them for the next launch

	private var keepsDrafts: Bool {
		SettingsKeys.Input.keepsDrafts.value
	}

	/// Reads the drafts of the last launch, once the conversations they belong
	/// to are there. Until this is called nothing is written either.
	func restore() {
		guard case .untouched = storage else { return }
		storage = .loading(Task { [weak self, store] in
			guard SettingsKeys.Input.keepsDrafts.value else {
				await store.removeAll()
				self?.finishLoading([])
				return
			}
			let drafts = await store.load()
			self?.finishLoading(drafts)
		})
	}

	private func finishLoading(_ drafts: [StoredDraft]) {
		if case .loading = storage {
			storage = .ready
		}
		guard keepsDrafts else { return }
		for draft in drafts {
			adopt(draft)
		}
		/* The conversation that was open at the last quit is open again already.
		 Text typed into it since then is not disturbed. */
		if fieldDraft == nil, let identifier = window?.selectedItem?.uniqueIdentifier {
			bringBack(to: identifier)
		}
		// Drops from the file what is no longer anybody's.
		scheduleWrite()
	}

	/// Takes a stored draft whose conversation still exists on its connection.
	private func adopt(_ draft: StoredDraft) {
		guard waiting[draft.conversation] == nil, let field,
		      let conversation = window?.chatSession
		      	.findConversation(withId: draft.conversation, onSessionWithId: draft.session)
		else { return }
		let text = NSAttributedString(
			storedDraft: draft.text, font: field.preferredFont, color: field.preferredFontColor
		)
		let reply = draft.reply.map {
			InputReply.message(identifier: $0.identifier, nickname: $0.nickname, excerpt: $0.excerpt)
		}
		let returned = InputDraft(text: text, reply: reply, edited: draft.edited)
		guard DraftEligibility.mayStore(returned, in: conversation) else { return }
		waiting[draft.conversation] = returned
	}

	/// Returns once the drafts ``restore()`` asked for are back.
	func restored() async {
		guard case let .loading(loading) = storage else { return }
		await loading.value
	}

	/// The setting that keeps drafts was turned on or off.
	func settingDidChange() {
		if keepsDrafts {
			write()
		} else {
			writeTimer.stop()
			enqueue { await $0.removeAll() }
		}
	}

	/** Writes the drafts as they are now, for the last time.

	 Called while the window still has its conversation open. The task ends once
	 the file is written; without one there is nothing to wait for. */
	func finishForTermination() -> Task<Void, Never>? {
		writeTimer.stop()
		switch storage {
		case .untouched, .finished:
			return storeWork
		case .ready:
			write()
			storage = .finished
			return storeWork
		case let .loading(loading):
			storage = .finished
			return Task {
				await loading.value
				enqueueWrite()
				await storeWork?.value
			}
		}
	}

	private func scheduleWrite() {
		guard case .ready = storage, keepsDrafts else { return }
		writeTimer.startIfIdle(Self.writeInterval)
	}

	private func write() {
		guard case .ready = storage else { return }
		writeTimer.stop()
		enqueueWrite()
	}

	private func enqueueWrite() {
		guard keepsDrafts else { return }
		let drafts = storableDrafts()
		enqueue { await $0.save(drafts) }
	}

	private func enqueue(_ work: @escaping @Sendable (DraftStore) async -> Void) {
		storeWork = Task { [store, earlier = storeWork] in
			await earlier?.value
			await work(store)
		}
	}

	/// Every draft that may be stored, as the file holds it.
	private func storableDrafts() -> [StoredDraft] {
		var drafts = waiting
		if let fieldOwner, let draft = fieldDraft {
			drafts[fieldOwner] = drafts[fieldOwner].map { Self.combine(draft, with: $0).draft } ?? draft
		}
		return drafts.compactMap { identifier, draft in
			guard let conversation = window?.chatSession.findItem(withId: identifier) as? Conversation,
			      let session = conversation.associatedSession,
			      Self.returnsNextLaunch(conversation, on: session),
			      DraftEligibility.mayStore(draft, in: conversation)
			else { return nil }
			return StoredDraft(
				session: session.uniqueIdentifier,
				conversation: identifier,
				text: draft.text.storedDraft,
				reply: draft.publicReply,
				edited: draft.edited
			)
		}
	}

	/// The text of a conversation that is not restored would never be read.
	private static func returnsNextLaunch(_ conversation: Conversation, on session: ServerSession) -> Bool {
		ServerConfigPolicy.storedConversationConfigurations(
			from: [conversation],
			rememberDirectConversations: session.environment.settings.remembersDirectConversations
		).isEmpty == false
	}
}

private extension InputDraft {
	var publicReply: StoredDraft.Reply? {
		guard case let .message(identifier, nickname, excerpt) = reply else { return nil }
		return StoredDraft.Reply(identifier: identifier, nickname: nickname, excerpt: excerpt)
	}
}

extension NSAttributedString {
	fileprivate static let neverStored = Key("Glasstual.neverStored")

	/// Whether any part of the text comes from where nothing may be stored.
	var isNeverStored: Bool {
		var isMarked = false
		enumerateAttribute(Self.neverStored, in: NSRange(location: 0, length: length)) { value, _, stop in
			guard value != nil else { return }
			isMarked = true
			stop.pointee = true
		}
		return isMarked
	}

	func markedNeverStored() -> NSAttributedString {
		let text = NSMutableAttributedString(attributedString: self)
		text.markNeverStored()
		return text
	}
}

private extension NSMutableAttributedString {
	func markNeverStored() {
		addAttribute(Self.neverStored, value: true, range: NSRange(location: 0, length: length))
	}
}

/** Formatting codes describe one line, and reading them turns a line break into
 a space. So each line of a draft is written and read on its own. */
private extension NSAttributedString {
	convenience init(storedDraft: String, font: NSFont, color: NSColor) {
		let text = NSMutableAttributedString()
		for (index, line) in storedDraft.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
			if index > 0 {
				text.append(NSAttributedString(string: "\n", attributes: [.font: font, .foregroundColor: color]))
			}
			text.append(TranscriptFormattedText.render(
				String(line), with: TranscriptFormattingAttributes(preferredFont: font, preferredFontColor: color)
			))
		}
		self.init(attributedString: text)
	}

	var storedDraft: String {
		string.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
			attributedSubstring(from: NSRange(line.startIndex ..< line.endIndex, in: string)).stringFormattedForIRC
		}.joined(separator: "\n")
	}
}
