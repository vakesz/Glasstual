// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import Observation

struct HighlightLogRow: Identifiable, Equatable {
	let id: String
	let entry: HighlightRecord
	let conversationName: String
	let message: AttributedString
	let plainMessage: String
	let time: Date

	/// `conversation` is the one `entry` was logged in, while it is still open.
	init(entry: HighlightRecord, in conversation: Conversation?) {
		id = "\(entry.sessionId):\(entry.conversationId):\(entry.lineNumber)"
		self.entry = entry
		conversationName = conversation?.name ?? ApplicationStrings.unknownValue

		let line = entry.lineLogged
		let formattedMessage = if line.lineType == .action {
			String(localized: .ChatNotifications.bodyActionWithNickname(line.nickname ?? "", line.messageBody))
		} else {
			String(
				localized: .ChatNotifications.bodyMessageWithNickname(
					line.formattedNickname(in: conversation) ?? "",
					line.messageBody
				)
			)
		}
		let renderedMessage = (formattedMessage as NSString).attributedString(
			withIRCFormatting: NSFont.preferredFont(forTextStyle: .body),
			preferredFontColor: .controlTextColor
		) ?? NSAttributedString(string: formattedMessage)
		message = AttributedString(renderedMessage)
		plainMessage = renderedMessage.string
		time = entry.timeLogged
	}

	/// How long ago the highlight arrived, as of `now`. The table redraws
	/// this every minute.
	func timeLabel(relativeTo now: Date) -> String {
		DateFormatting.relativeTime(of: time, relativeTo: now)
	}

	/** The row as the pasteboard gets it.

	 The time is written out in full. "5 minutes ago" is already wrong by the
	 time it is pasted anywhere, and the table used to put exactly that on the
	 pasteboard. */
	var copyText: String {
		"\(time.formatted(date: .abbreviated, time: .shortened))\t\(conversationName)\t\(plainMessage)"
	}
}

struct HighlightLogComparator: SortComparator {
	enum Field: Hashable, Sendable {
		case conversation
		case time
	}

	let field: Field
	var order: SortOrder

	func compare(_ lhs: HighlightLogRow, _ rhs: HighlightLogRow) -> ComparisonResult {
		let result = switch field {
		case .conversation:
			lhs.conversationName.localizedCaseInsensitiveCompare(rhs.conversationName)
		case .time:
			lhs.time.compare(rhs.time)
		}

		return result.ordered(by: order)
	}
}

@Observable
final class HighlightLogModel {
	var rows: [HighlightLogRow] = []
	var selection: Set<String> = []
	/// Whether the last message the reader opened could not be shown.
	var revealFailed = false
	var sortOrder: [HighlightLogComparator] = [
		HighlightLogComparator(field: .time, order: .reverse),
	]

	/// The conversation with an identifier, while it is still open.
	@ObservationIgnored private let findConversation: (String) -> Conversation?

	init(findConversation: @escaping (String) -> Conversation? = { _ in nil }) {
		self.findConversation = findConversation
	}

	var selectedCopyItems: [String] {
		let selectedRows = rows.filter { selection.contains($0.id) }
		guard selectedRows.isEmpty == false else { return [] }
		return [selectedRows.map(\.copyText).joined(separator: "\n")]
	}

	func replace(with entries: [HighlightRecord]) {
		rows = entries.map(row)
		selection = []
		sort(using: sortOrder)
	}

	private func row(for entry: HighlightRecord) -> HighlightLogRow {
		HighlightLogRow(entry: entry, in: findConversation(entry.conversationId))
	}

	func addEntries(_ entries: [HighlightRecord]) {
		guard entries.isEmpty == false else { return }
		rows.append(contentsOf: entries.map(row))
		sort(using: sortOrder)
	}

	func clear() {
		rows = []
		selection = []
	}

	func sort(using order: [HighlightLogComparator]) {
		rows.sort(using: order)
	}

	func entry(withID id: String) -> HighlightRecord? {
		rows.first { $0.id == id }?.entry
	}
}

/** The highlight logs the application has open, one window per connection.

 The scene bridge installs and opens the windows; what each one is showing
 belongs to this feature, which is why the application shell no longer names a
 highlight log. */
@MainActor
final class HighlightLogWindowSessions {
	private let windows: KeyedWindowSessions<HighlightLogWindow>
	/// Shows a highlight's message in the main window.
	private let reveal: (HighlightRecord) async -> Bool

	init(
		scenes: ApplicationScenes,
		restore: @escaping @MainActor (String) -> ServerSession?,
		reveal: @escaping (HighlightRecord) async -> Bool
	) {
		self.reveal = reveal
		windows = KeyedWindowSessions(
			scenes: scenes,
			sceneID: ApplicationSceneID.highlightLog,
			makeRestored: { HighlightLogWindow(session: $0, reveal: reveal) },
			restore: restore
		)
	}

	/// Opens `session`'s log, or brings the window it already has forward.
	func open(for session: ServerSession) {
		let sessionIdentifier = session.uniqueIdentifier
		windows.open(key: sessionIdentifier) { [reveal] in HighlightLogWindow(session: session, reveal: reveal) }
	}

	/// The log of a window that is open, and nothing more: a highlight logged
	/// while no window is showing has nowhere to go.
	func visible(for sessionIdentifier: String) -> HighlightLogWindow? {
		windows.visible(key: sessionIdentifier)
	}

	/// What the window for `sessionIdentifier` shows, made on the spot for a
	/// window the system is opening on its own.
	func log(for sessionIdentifier: String) -> HighlightLogWindow? {
		windows.restore(key: sessionIdentifier)
	}

	/// The log of a connection that is being taken away has nothing left to jump
	/// into, so the window goes with it.
	func close(for sessionIdentifier: String) {
		windows.close(key: sessionIdentifier)
	}

	func didClose(for sessionIdentifier: String) {
		windows.didClose(key: sessionIdentifier)
	}
}

/** One connection's logged highlights, as its own window.

 A modal sheet was the wrong shape for a table whose only purpose is to jump into
 the transcript: choosing a row had to dismiss the sheet to get there, and going
 back for the next one meant reopening it. The window stays up, the transcript
 moves behind it, and highlights logged while it is open are added as they
 arrive. */
@MainActor
@Observable
final class HighlightLogWindow: SessionScoped {
	let session: ServerSession
	let sessionId: String?

	let model: HighlightLogModel

	/// Shows a highlight's message, answering whether it could be found.
	@ObservationIgnored private let reveal: (HighlightRecord) async -> Bool

	init(session: ServerSession, reveal: @escaping (HighlightRecord) async -> Bool) {
		self.session = session
		self.reveal = reveal
		model = HighlightLogModel { [weak session] identifier in
			session?.conversationList.first { $0.uniqueIdentifier == identifier }
		}
		sessionId = session.uniqueIdentifier
		model.replace(with: session.cachedHighlights)
	}

	var networkName: String {
		session.networkNameAlt
	}

	func addEntry(_ newEntry: HighlightRecord) {
		model.addEntries([newEntry])
	}

	func clearHighlights() {
		model.clear()
		session.clearCachedHighlights()
	}

	/** Shows the message a highlight was logged for, in its conversation.

	 The window stays open: the log exists to move around the transcript with,
	 and closing it on every jump would make a second one a second trip through
	 the menu. */
	func activateHighlight(withID id: String) async {
		guard let entry = model.entry(withID: id) else { return }
		model.revealFailed = await reveal(entry) == false
	}
}
