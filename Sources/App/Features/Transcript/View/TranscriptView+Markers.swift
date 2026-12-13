// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation

extension TranscriptView {
	/** A marker paragraph: its caption, centred, with hairlines either side
	 drawn by the paragraph's layout fragment.

	 The unread boundary and the current-session boundary share the drawing
	 and differ in colour: the unread boundary is where the reader stopped,
	 in the theme's unread role; the session boundary separates history from
	 an earlier launch, as quiet as the clock. A date stands alone. The
	 caption is always drawn, so the words are there for a reader who cannot
	 tell the colours apart, and they are what an assistive reader hears. */
	func render(_ marker: TranscriptMarker, lineNumber: String) -> NSAttributedString {
		let controller = themeStore
		let palette = controller.theme.palette
		let paragraph = NSMutableParagraphStyle()
		paragraph.alignment = .center
		let captionSize = max(9, effectiveFont(controller).pointSize - 2)
		let text: String
		let color: NSColor
		let font: NSFont
		var ruleColor: NSColor?
		switch marker {
		case let .date(value):
			text = value
			/* A date is clock-like text, the same as the timestamp column, and
			 shares its role. */
			color = themeColor(palette.timestampText)
			font = NSFont.systemFont(ofSize: max(9, effectiveFont(controller).pointSize - 1), weight: .medium)
			paragraph.paragraphSpacing = 6
		case let .currentSession(value):
			text = value
			color = themeColor(palette.timestampText)
			font = NSFont.systemFont(ofSize: captionSize, weight: .medium)
			paragraph.paragraphSpacingBefore = 8
			paragraph.paragraphSpacing = 6
			ruleColor = color.withAlphaComponent(0.3)
		case let .unread(value):
			text = value
			color = themeColor(palette.unreadMarker)
			font = NSFont.systemFont(ofSize: captionSize, weight: .semibold)
			paragraph.paragraphSpacingBefore = 6
			paragraph.paragraphSpacing = 6
			ruleColor = color.withAlphaComponent(0.6)
		}
		var attributes: [NSAttributedString.Key: Any] = [
			.font: font,
			.foregroundColor: color,
			.paragraphStyle: paragraph,
			.transcriptLineNumber: lineNumber,
		]
		if let ruleColor {
			attributes[.transcriptRuleColor] = ruleColor
		}
		return NSAttributedString(string: "\(text)\n", attributes: attributes)
	}
}
