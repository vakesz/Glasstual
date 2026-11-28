// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

extension TranscriptView {
	/** Hands a decorated paragraph the fragment that draws its decorations:
	 a marker's hairlines, a mentioning row's tint, reaction capsules. Pure:
	 the answer comes from the paragraph's own attributes, and nothing of the
	 view is read. */
	nonisolated func textLayoutManager( // nonisolated: pure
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
		var hasPill = false
		string.enumerateAttribute(.transcriptPill, in: NSRange(location: 0, length: string.length)) { value, _, stop in
			if value != nil {
				hasPill = true
				stop.pointee = true
			}
		}
		guard ruleColor != nil || rowTint != nil || hasPill else {
			return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
		}
		return TranscriptDecorationLayoutFragment(
			textElement: textElement,
			range: textElement.elementRange,
			ruleColor: ruleColor,
			rowTint: rowTint
		)
	}
}

extension TranscriptView: NSPopoverDelegate {
	func popoverDidClose(_ notification: Notification) {
		if notification.object as? NSPopover === memberInformationPopover {
			memberInformationPopover = nil
			memberInformationAnchorLine = nil
		}
	}
}
