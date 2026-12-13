// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the controller asks about the lines on screen, answered here.

 The filtering and the indexes stay with the view that owns the lines; the
 controller combines these answers with what it holds itself. */
extension TranscriptView {
	/// The newest server timestamp among the conversation lines on screen.
	var lastRenderedConversationLineDate: Date? {
		document.lines.filter(\.lineType.isConversation).compactMap(\.serverTimestamp).max()
	}

	/// The newest receipt time among the conversation lines on screen.
	var newestDisplayedConversationLineDate: Date? {
		document.lines.filter(\.lineType.isConversation).map(\.receivedAt).max()
	}

	/// How many conversation lines on screen were received after `date`.
	func conversationLineCount(after date: Date) -> Int {
		document.lines.count { $0.lineType.isConversation && $0.receivedAt > date }
	}

	/** The message identifier of the newest line on screen the caller's rule
	 accepts, scanning newest first. The rule answers with the identifier of a
	 row it accepts, or `nil` for one it passes over, so the caller's checks on
	 kind, sender and redactions stay where they are. */
	func newestMessageIdentifier(matching matches: (TranscriptRow) -> String?) -> String? {
		for row in document.lines.reversed() {
			if let identifier = matches(row) {
				return identifier
			}
		}
		return nil
	}

	/// The oldest line on screen, or `nil` while none is drawn.
	var oldestDisplayedLine: TranscriptRow? {
		document.lines.first
	}

	/// The newest line on screen, or `nil` while none is drawn.
	var newestDisplayedLine: TranscriptRow? {
		document.lines.last
	}

	/// The message identifier the line `lineNumber` names carries, or `nil`
	/// when no such line is drawn or it carries none.
	func messageIdentifier(forLineNumber lineNumber: String) -> String? {
		guard let index = document.index(ofLine: lineNumber) else { return nil }
		return document[index].messageIdentifier
	}

	/// Whether a line on screen carries `identifier` as its message identifier.
	func containsMessageIdentifier(_ identifier: String) -> Bool {
		document.ordinals(ofMessage: identifier) != nil
	}

	/// The line number of the first line on screen `identifier` names, under
	/// either identifier a restored row answers to.
	func firstDisplayedLineNumber(matching identifier: String) -> String? {
		document.lines.first { $0.matches(identifier: identifier) }?.lineNumber
	}

	/// The line number of the first conversation line on screen received at or
	/// after `date`.
	func firstDisplayedConversationLineNumber(onOrAfter date: Date) -> String? {
		document.lines.first { $0.receivedAt >= date && $0.lineType.isConversation }?.lineNumber
	}

	/// The line number of the first line on screen carrying
	/// `identifier` as its message identifier.
	func firstDisplayedLineNumber(forMessageIdentifier identifier: String) -> String? {
		document.lines.first { MessageIdentifierKey.equal($0.messageIdentifier, identifier) }?.lineNumber
	}

	/// The message the line `lineNumber` names replies to, or `nil` when no
	/// such line is drawn or it replies to nothing.
	func replyToMessageIdentifier(forLineNumber lineNumber: String) -> String? {
		document.lines.first { $0.matches(identifier: lineNumber) }?.replyToMessageIdentifier
	}

	/// The line numbers of the highlights on screen, in the order drawn.
	var highlightedLineNumbers: [String] {
		document.lines.compactMap { $0.body.isHighlight ? $0.lineNumber : nil }
	}

	/// Every identifier a line on screen answers to, for telling drawn lines
	/// from ones still pending.
	var displayedLineIdentifiers: Set<String> {
		Set(document.lines.flatMap { [$0.lineNumber, $0.historyCursor?.lineIdentifier].compactMap(\.self) })
	}

	/// The lines on screen a replay starts from.
	var replayLines: [TranscriptRow] {
		document.lines
	}
}
