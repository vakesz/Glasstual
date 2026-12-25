// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation

/** What the transcript writes into its own text beside the characters: which
 line and which message a run belongs to, what clicking it does, and the pieces
 of layout that are not text at all.

 Every key is namespaced, because the storage is an `NSTextStorage` the system's
 own machinery also reads. */
nonisolated extension NSAttributedString.Key {
	static let transcriptLineNumber = NSAttributedString.Key("GlasstualTranscriptLineNumber")
	/// The name the run itself spells: the author's, on the name that heads the
	/// line, and the mentioned member's, on a mention inside a message.
	static let transcriptNickname = NSAttributedString.Key("GlasstualTranscriptNickname")
	/** Who wrote the line this run belongs to. Every run of a line carries it,
	 including the timestamp and the body, which is what lets a reply raised
	 from anywhere in a message name its author. */
	static let transcriptLineNickname = NSAttributedString.Key("GlasstualTranscriptLineNickname")
	static let transcriptLineType = NSAttributedString.Key("GlasstualTranscriptLineType")
	static let transcriptMessageIdentifier = NSAttributedString.Key("GlasstualTranscriptMessageIdentifier")
	static let transcriptExcerpt = NSAttributedString.Key("GlasstualTranscriptExcerpt")
	/// An `XDCCPackReference` the whole line describes, which the context menu
	/// offers to request.
	static let transcriptXDCCPack = NSAttributedString.Key("GlasstualTranscriptXDCCPack")
	/// A `TranscriptAction`: what the run stands for when it is clicked.
	static let transcriptAction = NSAttributedString.Key("GlasstualTranscriptAction")
	/// The first row in an expandable group, carried by its disclosure link.
	static let transcriptFoldLineNumber = NSAttributedString.Key("GlasstualTranscriptFoldLineNumber")
	/// A `TranscriptReactionTarget`: the run is a reaction chip, and clicking
	/// it reacts to that message.
	static let transcriptReaction = NSAttributedString.Key("GlasstualTranscriptReaction")
	/// The address an inline image was fetched from, on the character that
	/// draws it.
	static let transcriptInlineImage = NSAttributedString.Key("GlasstualTranscriptInlineImage")
	/// A `TranscriptInlineImagePlaceholder.Key`, on the character that draws a
	/// placeholder for an image that waits for the reader.
	static let transcriptInlineImagePlaceholder = NSAttributedString.Key("GlasstualTranscriptInlineImagePlaceholder")
	static let transcriptSelectionSegment = NSAttributedString.Key("GlasstualTranscriptSelectionSegment")
	/** Characters the transcript drew for its own layout rather than for the
	 text: the narrow spaces that pad a reaction chip and the isolates wire
	 text is drawn inside. Copying
	 leaves exactly these out, and nothing the sender typed. */
	static let transcriptPadding = NSAttributedString.Key("GlasstualTranscriptPadding")
	/** Hairlines drawn either side of the paragraph's centred caption, in this
	 colour; the paragraph's layout fragment is a
	 `TranscriptDecorationLayoutFragment`. They stand in for an `NSTextBlock`
	 border: text blocks are TextKit 1 features, and a view whose storage
	 holds one is silently moved back to TextKit 1, where the transcript's
	 bottom alignment does not exist. */
	static let transcriptRuleColor =
		NSAttributedString.Key("GlasstualTranscriptRuleColor")
	/// An `NSColor` the paragraph that starts with it is grounded on, edge to
	/// edge: the tint of a row that mentions the reader.
	static let transcriptRowTint =
		NSAttributedString.Key("GlasstualTranscriptRowTint")
	/// A `TranscriptShapeStyle`: the run is what somebody said, drawn in a
	/// rounded bubble of this style by the paragraph's layout fragment.
	static let transcriptBubble =
		NSAttributedString.Key("GlasstualTranscriptBubble")
	/// The delivery symbol, an `NSImage`, the bubble draws in its bottom corner.
	/// The run that carries it only keeps the room.
	static let transcriptBubbleMark =
		NSAttributedString.Key("GlasstualTranscriptBubbleMark")
	/// A `TranscriptShapeStyle`: the run is drawn on a capsule, as a reaction
	/// chip is. The paragraph's layout fragment draws it, for the reason a rule
	/// is drawn there.
	static let transcriptPill =
		NSAttributedString.Key("GlasstualTranscriptPill")
}
