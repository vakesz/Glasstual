// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import IRCProtocol

extension TranscriptView {
	func appendDeliveryAndReactions(
		for line: TranscriptRow,
		to result: NSMutableAttributedString,
		paragraph: NSParagraphStyle
	) {
		if bubbleStyle(for: line) == nil {
			appendDeliveryState(for: line, to: result, paragraph: paragraph)
			appendReactions(for: line, to: result, paragraph: paragraph)
		} else {
			/* The mark goes in the bubble's bottom corner, so it comes last. */
			appendReactions(for: line, to: result, paragraph: paragraph)
			appendDeliveryState(for: line, to: result, paragraph: paragraph)
		}
	}

	/// How one delivery state is drawn. The symbol is what carries the meaning;
	/// the colour only reinforces it, so a reader who cannot tell the colours
	/// apart still can.
	private struct DeliveryPresentation {
		let symbol: String
		let label: String
		let color: NSColor
	}

	private func deliveryPresentation(for line: TranscriptRow) -> DeliveryPresentation? {
		let controller = themeStore
		let palette = controller.theme.palette
		let clock = themeColor(palette.timestampText)
		return switch line.deliveryState {
		case .pending:
			DeliveryPresentation(symbol: "clock", label: String(localized: .Transcript.pending), color: clock)
		case .delivered:
			DeliveryPresentation(symbol: "checkmark", label: String(localized: .Transcript.delivered), color: clock)
		case .failed:
			DeliveryPresentation(
				symbol: "exclamationmark.triangle.fill",
				label: String(localized: .Transcript.failed),
				color: themeColor(palette.failure)
			)
		case .none:
			nil
		}
	}

	/** The state's symbol after the message. In a bubble the run only keeps the
	 room, and the bubble draws the symbol in its bottom corner: the last line
	 may end well short of it. A reason for a failure is a line of its own there. */
	private func appendDeliveryState(
		for line: TranscriptRow,
		to result: NSMutableAttributedString,
		paragraph: NSParagraphStyle
	) {
		guard let presentation = deliveryPresentation(for: line) else { return }
		let controller = themeStore
		let font = NSFont.systemFont(ofSize: max(9, effectiveFont(controller).pointSize - 1))
		var attributes = lineAttributes(for: line)
		attributes[.font] = font
		attributes[.paragraphStyle] = paragraph
		attributes[.foregroundColor] = presentation.color
		attributes[.toolTip] = presentation.label
		/* The glyph is the whole of the state for a sighted reader, so the words
		 have to be somewhere an assistive reader can still reach them. */
		attributes[.accessibilityCustomText] = [presentation.label]

		let isInBubble = bubbleStyle(for: line) != nil
		let reason = line.deliveryState == .failed ? line.deliveryFailureReason ?? "" : ""
		let piece = NSMutableAttributedString(
			string: isInBubble && reason.isEmpty == false ? TranscriptMetrics.lineSeparator : "  "
		)
		let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
			.applying(NSImage.SymbolConfiguration(paletteColors: [presentation.color]))
		if let symbol = NSImage(systemSymbolName: presentation.symbol, accessibilityDescription: presentation.label)?
			.withSymbolConfiguration(configuration)
		{
			let attachment = NSTextAttachment()
			if isInBubble, reason.isEmpty {
				let room = NSImage(size: symbol.size, flipped: false) { _ in true }
				room.accessibilityDescription = presentation.label
				attachment.image = room
				attributes[.transcriptBubbleMark] = symbol
			} else {
				attachment.image = symbol
			}
			piece.append(NSAttributedString(attachment: attachment))
		} else {
			piece.append(NSAttributedString(string: presentation.label))
		}
		piece.addAttributes(attributes, range: NSRange(location: 0, length: piece.length))
		if reason.isEmpty == false {
			piece.append(NSAttributedString(string: " ", attributes: attributes))
			TranscriptIsolate.appendIsolated(
				NSAttributedString(string: ControlCharacterDisposition.singleLine(reason), attributes: attributes),
				to: piece,
				isolateAttributes: attributes
			)
		}
		result.append(piece)
	}

	/** Draws each reaction as a chip: one run on a capsule, carrying the
	 message and the emoji it stands for so a click on it reacts with that
	 emoji, or takes the reader's own reaction back. A chip the reader is part
	 of stands on the theme's outgoing ground, outlined, with its count in a
	 heavier weight.

	 A chip is a run rather than an attachment on purpose -- attachment cells
	 are a TextKit 1 feature, and a storage that holds one moves the whole
	 transcript back to TextKit 1, where its bottom alignment does not exist.
	 The capsule is drawn by the paragraph's layout fragment.

	 In a bubble the chips have a line of their own under the message, and the
	 bubble grows around it. */
	private func appendReactions(
		for line: TranscriptRow,
		to result: NSMutableAttributedString,
		paragraph: NSParagraphStyle
	) {
		guard line.reactions.isEmpty == false else { return }
		let controller = themeStore
		let palette = controller.theme.palette
		let font = NSFont.systemFont(ofSize: max(9, effectiveFont(controller).pointSize - 1))
		let identifier = line.messageIdentifier ?? ""
		let session = viewController?.associatedSession
		let isInBubble = bubbleStyle(for: line) != nil
		/* On a bubble's colour a chip is told apart by the ground around it. */
		let othersFill = isInBubble
			? themeColor(palette.background).withAlphaComponent(0.7)
			: themeColor(palette.secondaryText).withAlphaComponent(0.12)
		let readersFill = themeColor(isInBubble ? palette.background : palette.bubbleOutgoing)
		var separator = isInBubble ? TranscriptMetrics.lineSeparator : "  "
		for emoji in line.reactions.keys.sorted() {
			let nicknames = line.reactions[emoji] ?? []
			let count = nicknames.count
			guard count > 0 else { continue }
			let includesReader = session.map { session in nicknames.contains { session.nicknameIsMyself($0) } } ?? false
			var attributes = lineAttributes(for: line)
			attributes[.font] = font
			attributes[.paragraphStyle] = paragraph
			attributes[.foregroundColor] = themeColor(palette.primaryText)
			attributes[.transcriptPill] = includesReader
				? TranscriptShapeStyle(
					fill: readersFill,
					stroke: themeColor(palette.link).withAlphaComponent(0.55)
				)
				: TranscriptShapeStyle(fill: othersFill, stroke: nil)
			attributes[.accessibilityCustomText] = includesReader
				? [
					String(localized: .Transcript.reactionAccessibilityIncludingYou(emoji, arg2: count)),
					String(localized: .Transcript.removeYourReaction),
				]
				: [String(localized: .Transcript.reactionAccessibility(emoji, arg2: count))]
			if identifier.isEmpty == false {
				attributes[.transcriptReaction] = TranscriptReactionTarget(
					messageIdentifier: identifier, emoji: emoji, includesReader: includesReader
				)
				attributes[.cursor] = NSCursor.pointingHand
				if includesReader {
					attributes[.toolTip] = String(localized: .Transcript.removeYourReaction)
				}
			}
			result.append(NSAttributedString(string: separator, attributes: [
				.paragraphStyle: paragraph, .font: font, .transcriptPadding: true,
			]))
			if separator == TranscriptMetrics.lineSeparator {
				/* Nothing to see: its font makes the line taller, which keeps
				 the chips off the words above and the bubble's edge below. */
				result.append(NSAttributedString(string: "\u{2060}", attributes: [
					.paragraphStyle: paragraph, .transcriptPadding: true,
					.font: NSFont.systemFont(ofSize: font.pointSize * TranscriptMetrics.bubbleReactionLineScale),
				]))
			}
			separator = "  "
			/* Narrow no-break spaces stand in for the padding a run cannot have,
			 and keep the chip on one line. They are marked as padding, and so is
			 nothing the reaction itself spells. */
			var padding = attributes
			padding[.transcriptPadding] = true
			result.append(NSAttributedString(string: "\u{202F}", attributes: padding))
			TranscriptIsolate.appendIsolated(
				NSAttributedString(string: ControlCharacterDisposition.singleLine(emoji), attributes: attributes),
				to: result,
				isolateAttributes: attributes
			)
			var countAttributes = attributes
			if includesReader {
				countAttributes[.font] = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
			}
			result.append(NSAttributedString(string: "\u{00A0}\(count)", attributes: countAttributes))
			result.append(NSAttributedString(string: "\u{202F}", attributes: padding))
		}
	}
}
