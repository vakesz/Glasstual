// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** Hands a decorated paragraph the fragment that draws its decorations: a
 marker's hairlines, a mentioning row's tint, a bubble, reaction capsules. The answer
 comes from the paragraph's own attributes alone, so the transcript on screen
 and the copy laid out for paper draw the same thing.

 A layout manager holds its delegate weakly: whoever owns the text view keeps
 this object as well. */
final nonisolated class TranscriptDecorationLayoutDelegate: NSObject, NSTextLayoutManagerDelegate { // nonisolated: immutable
	func textLayoutManager(
		_: NSTextLayoutManager,
		textLayoutFragmentFor _: any NSTextLocation,
		in textElement: NSTextElement
	) -> NSTextLayoutFragment {
		guard let paragraph = textElement as? NSTextParagraph,
		      paragraph.attributedString.length > 0
		else {
			return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
		}
		let string = paragraph.attributedString
		let ruleColor = string.attribute(.transcriptRuleColor, at: 0, effectiveRange: nil) as? NSColor
		let rowTint = string.attribute(.transcriptRowTint, at: 0, effectiveRange: nil) as? NSColor
		let bubble = string.attribute(.transcriptBubble, at: 0, effectiveRange: nil) as? TranscriptShapeStyle
		var hasPill = false
		string.enumerateAttribute(.transcriptPill, in: NSRange(location: 0, length: string.length)) { value, _, stop in
			if value != nil {
				hasPill = true
				stop.pointee = true
			}
		}
		guard ruleColor != nil || rowTint != nil || bubble != nil || hasPill else {
			return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
		}
		return TranscriptDecorationLayoutFragment(
			textElement: textElement,
			range: textElement.elementRange,
			ruleColor: ruleColor,
			rowTint: rowTint,
			bubble: bubble
		)
	}
}
