// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import Foundation
import IRCProtocol

/** What a point in the transcript names. Every question a click or a context
 menu asks — the link under it, the reaction chip, the nickname, the line it
 belongs to — is a question about one character, and this is where a point is
 turned into one. */
extension TranscriptView {
	func contextTarget(at point: NSPoint) -> TranscriptContextTarget {
		contextTarget(atCharacterIndex: characterIndex(at: point))
	}

	func selectedContextTarget() -> TranscriptContextTarget {
		let selection = textView.selectedRange()
		return contextTarget(atCharacterIndex: selection.location == NSNotFound ? nil : selection.location)
	}

	private func contextTarget(atCharacterIndex index: Int?) -> TranscriptContextTarget {
		guard let storage = textView.textStorage, let index, index >= 0, index < storage.length
		else { return TranscriptContextTarget() }
		let attributes = storage.attributes(at: index, effectiveRange: nil)
		return TranscriptContextTarget(line: Self.contextLine(in: attributes), subject: Self.contextSubject(in: attributes))
	}

	private static func contextLine(in attributes: [NSAttributedString.Key: Any]) -> TranscriptContextTarget.Line? {
		guard let number = attributes[.transcriptLineNumber] as? String else { return nil }
		func text(_ key: NSAttributedString.Key) -> String? {
			guard let value = attributes[key] as? String, value.isEmpty == false else { return nil }
			return value
		}
		return TranscriptContextTarget.Line(
			number: number,
			messageIdentifier: text(.transcriptMessageIdentifier),
			kind: attributes[.transcriptLineType] as? ChatLineKind,
			nickname: text(.transcriptLineNickname),
			excerpt: text(.transcriptExcerpt),
			xdccPack: attributes[.transcriptXDCCPack] as? XDCCPackReference
		)
	}

	/** A character can carry several of these: a fold summary is drawn as a
	 link, and so is a picture that has one. The first in this order is what the
	 reader pointed at. */
	private static func contextSubject(in attributes: [NSAttributedString.Key: Any]) -> TranscriptContextTarget.Subject {
		if let lineNumber = attributes[.transcriptFoldLineNumber] as? String {
			return .fold(lineNumber)
		}
		/* Only an inline image, not every attachment: a delivery receipt is a
		 symbol drawn the same way, and it is not a picture to copy or save. */
		if let address = attributes[.transcriptInlineImage] as? String,
		   let image = (attributes[.attachment] as? NSTextAttachment)?.image
		{
			return .image(image, address: address)
		}
		if let link = attributes[.link] as? URL {
			return .link(link.absoluteString)
		}
		switch attributes[.transcriptAction] as? TranscriptAction {
		case let .nickname(name) where name.isEmpty == false: return .nickname(name)
		case let .channel(name): return .channel(name)
		default: break
		}
		if let nickname = attributes[.transcriptNickname] as? String, nickname.isEmpty == false {
			return .nickname(nickname)
		}
		return .text
	}

	/** Answers a click the text view has already handled.

	 A plain click on a name opens that member's profile at once. Double-clicking
	 a name opens a conversation with them instead, and the second click takes
	 the popover the first one opened down again -- waiting out the double-click
	 interval before opening meant the profile trailed the click by however long
	 the reader's Double-click speed is set to. Everything else about the click
	 — the caret, the selection, a link the reader followed — was settled before
	 this ran. */
	func textViewClicked(_ click: TranscriptClick) {
		/* A click that left a selection behind was a drag over the text, and a
		 drag over a name selects the name rather than asking about its owner. */
		guard click.clickCount == 1, click.dragged == false, click.modifiers.isEmpty else { return }
		/* Checked before the selection: a click on an attachment may leave the
		 attachment itself selected. */
		if let placeholder = clickedInlineImagePlaceholder(at: click.point) {
			activateInlineImagePlaceholder(placeholder)
			return
		}
		guard textView.selectedRange().length == 0 else { return }
		if let reaction = clickedReaction(at: click.point) {
			commands.reactionChipClicked(reaction)
			return
		}
		guard let (nickname, range) = clickedNickname(at: click.point) else { return }
		showMemberInformation(for: nickname, spelledIn: range, clickedAt: click.point)
	}

	private func showMemberInformation(for nickname: String, spelledIn range: NSRange, clickedAt point: NSPoint) {
		guard let window else { return }
		let screenRect = textView.firstRect(forCharacterRange: range, actualRange: nil)
		/* A range the layout has not reached answers with an empty rect, and a
		 popover anchored to one points at the view's corner rather than at the
		 name; the click itself is always somewhere real. */
		let rect = screenRect.isEmpty
			? NSRect(origin: point, size: .zero).insetBy(dx: -1, dy: -1)
			: textView.convert(window.convertFromScreen(screenRect), from: nil)
		showMemberInformation(for: nickname, relativeTo: rect, of: textView)
		if memberInformationPopover != nil {
			memberInformationAnchorLine = document.index(ofLineContaining: range.location).map { document[$0].lineNumber }
		}
	}

	/** The image placeholder under a point. The insertion index a point names
	 is past a character once the point is over that character's trailing
	 half, so the character before it is a candidate too, and whichever one is
	 a placeholder has to be drawn under the point. */
	private func clickedInlineImagePlaceholder(at point: NSPoint) -> TranscriptInlineImagePlaceholder.Key? {
		guard let index = characterIndex(at: point), let window else { return nil }
		let screenPoint = window.convertPoint(toScreen: textView.convert(point, to: nil))
		for candidate in [index, index - 1] {
			guard let key = inlineImagePlaceholderKey(atCharacterIndex: candidate) else { continue }
			let frame = textView.firstRect(forCharacterRange: NSRange(location: candidate, length: 1), actualRange: nil)
			if frame.contains(screenPoint) {
				return key
			}
		}
		return nil
	}

	/// The reaction chip under a point, or nil where there is none.
	private func clickedReaction(at point: NSPoint) -> TranscriptReactionTarget? {
		let layoutPoint = layoutPoint(for: point)
		guard let fragment = textView.textLayoutManager?.textLayoutFragment(for: layoutPoint)
			as? TranscriptDecorationLayoutFragment
		else { return nil }
		return fragment.reaction(at: NSPoint(
			x: layoutPoint.x - fragment.layoutFragmentFrame.minX,
			y: layoutPoint.y - fragment.layoutFragmentFrame.minY
		))
	}

	/** The character a point in the text view names, or nil where the point is
	 not on the text at all.

	 Every question asked of a click -- the chip under it, the menu's target,
	 the name to show a profile for -- is a question about a character, and
	 `characterIndexForInsertion(at:)` answers a different one: it is the
	 nearest insertion point, so a click in the blank tail of a line, in the
	 gutter beside it, or below the last line all answer with a real character
	 that nothing was drawn at. Holding the point against the line fragment's
	 typographic bounds first is what makes the answer the character the reader
	 pointed at. */
	private func characterIndex(at point: NSPoint) -> Int? {
		guard let storage = textView.textStorage, storage.length > 0,
		      let layoutManager = textView.textLayoutManager
		else { return nil }
		let layoutPoint = layoutPoint(for: point)
		guard let fragment = layoutManager.textLayoutFragment(for: layoutPoint) else { return nil }
		let pointInFragment = NSPoint(
			x: layoutPoint.x - fragment.layoutFragmentFrame.minX,
			y: layoutPoint.y - fragment.layoutFragmentFrame.minY
		)
		guard fragment.textLineFragments.contains(where: { $0.typographicBounds.contains(pointInFragment) })
		else { return nil }
		return min(textView.characterIndexForInsertion(at: point), storage.length - 1)
	}

	/// Layout coordinates start at the container's origin, which the text view
	/// moves to keep a short transcript at the foot of the viewport.
	private func layoutPoint(for point: NSPoint) -> NSPoint {
		let origin = textView.textContainerOrigin
		return NSPoint(x: point.x - origin.x, y: point.y - origin.y)
	}

	/** The nickname under a point in the text view, and the characters that
	 spell it, or nil where there is none. Links are the text view's own, and
	 a click on one has already opened it. */
	private func clickedNickname(at point: NSPoint) -> (String, NSRange)? {
		guard let storage = textView.textStorage, var index = characterIndex(at: point) else { return nil }
		/* An insertion index rounds to the nearer boundary, so a click in the
		 right half of a name's last glyph answers with the character after the
		 name. Stepping back belongs to that case alone: the gap after a name
		 deliberately carries none of its action, and neither does whatever
		 follows an inline mention. */
		if index > 0, let boundary = insertionBoundaryX(at: index), layoutPoint(for: point).x < boundary {
			var runRange = NSRange(location: NSNotFound, length: 0)
			let previous = storage.attribute(
				.transcriptAction, at: index - 1, effectiveRange: &runRange
			) as? TranscriptAction
			if case .nickname = previous, NSMaxRange(runRange) == index {
				index -= 1
			}
		}
		guard storage.attribute(.link, at: index, effectiveRange: nil) == nil else { return nil }
		var range = NSRange(location: NSNotFound, length: 0)
		guard case let .nickname(nickname) = storage.attribute(
			.transcriptAction, at: index, effectiveRange: &range
		) as? TranscriptAction, nickname.isEmpty == false else { return nil }
		return (nickname, range)
	}

	/// Where an insertion boundary sits horizontally, in layout coordinates, so
	/// a click can be told from the glyph on either side of it.
	private func insertionBoundaryX(at index: Int) -> CGFloat? {
		guard let layoutManager = textView.textLayoutManager,
		      let contentManager = layoutManager.textContentManager,
		      let location = contentManager.location(contentManager.documentRange.location, offsetBy: index)
		else { return nil }
		var boundary: CGFloat?
		layoutManager.enumerateTextSegments(
			in: NSTextRange(location: location),
			type: .standard,
			options: [.rangeNotRequired]
		) { _, frame, _, _ in
			boundary = frame.minX
			return false
		}
		return boundary
	}

	@objc func contentDoubleClicked(_ recognizer: NSClickGestureRecognizer) {
		/* The first click opened the profile; the conversation this click opens
		 must not leave it behind. */
		closeMemberInformation()
		commands.doubleClicked(contextTarget(at: recognizer.location(in: textView)).subject)
	}
}
