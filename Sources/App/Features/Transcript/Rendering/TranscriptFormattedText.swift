// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

// AppKit: rendering IRC formatting builds attributed strings out of NSColor
// and NSFont.
import AppKit
import Foundation
import IRCProtocol

/// The font and colour a line of IRC formatting is drawn against where the text
/// carries none of its own.
struct TranscriptFormattingAttributes {
	var preferredFont: NSFont?
	var preferredFontColor: NSColor?
}

/** Turns IRC control codes into the attributed string an `NSTextView` draws.

 The transcript itself does not come through here: it renders a semantic
 ``TranscriptBody`` that holds no AppKit objects at all. This is the other path
 — the input field, the topic bar, the member list, the channel list and the
 highlight list, which show a line of IRC text the way the transcript would and
 need `NSFont`/`NSColor` attributes plus the `TextFormatterAttributeName` keys
 the formatting menu reads back out of a selection.

 Main-actor: building fonts and colours is presentation, and every caller is
 already there. */
enum TranscriptFormattedText {
	static func render(_ body: String, with attributes: TranscriptFormattingAttributes) -> NSAttributedString {
		let parsed = FormattingParser.parse(body)
		let result = NSMutableAttributedString(attributedString: parsed)
		parsed.enumerateAttributes(in: NSRange(location: 0, length: parsed.length)) { runAttributes, range, _ in
			result.addAttributes(appKitAttributes(from: runAttributes, with: attributes), range: range)
		}
		return result
	}

	private static func appKitAttributes(
		from runAttributes: [NSAttributedString.Key: Any],
		with attributes: TranscriptFormattingAttributes
	) -> [NSAttributedString.Key: Any] {
		var result: [NSAttributedString.Key: Any] = [:]
		let defaultColor = attributes.preferredFontColor
		var font = attributes.preferredFont
		if runAttributes[IRCFormattingAttribute.monospace] != nil, let current = font {
			font = NSFont.monospacedSystemFont(ofSize: current.pointSize, weight: .regular)
			result[NSAttributedString.Key(TextFormatterAttributeName.monospaceAttributeName.rawValue)] = true
		}
		if runAttributes[IRCFormattingAttribute.bold] != nil, let current = font {
			font = NSFontManager.shared.convert(current, toHaveTrait: .boldFontMask)
			result[NSAttributedString.Key(TextFormatterAttributeName.boldAttributeName.rawValue)] = true
		}
		if runAttributes[IRCFormattingAttribute.italic] != nil, let current = font {
			font = NSFontManager.shared.convert(current, toHaveTrait: .italicFontMask)
			result[NSAttributedString.Key(TextFormatterAttributeName.italicAttributeName.rawValue)] = true
		}
		result[.font] = font
		if runAttributes[IRCFormattingAttribute.strikethrough] != nil {
			result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
			result[NSAttributedString.Key(TextFormatterAttributeName.strikethroughAttributeName.rawValue)] = true
		}
		if runAttributes[IRCFormattingAttribute.underline] != nil {
			result[.underlineStyle] = NSUnderlineStyle.single.rawValue
			result[NSAttributedString.Key(TextFormatterAttributeName.underlineAttributeName.rawValue)] = true
		}
		let foreground = runAttributes[IRCFormattingAttribute.foregroundColor].map(drawable)
		let background = runAttributes[IRCFormattingAttribute.backgroundColor].map(drawable)
		if let foreground {
			result[IRCFormattingAttribute.foregroundColor] = foreground
			result[NSAttributedString.Key(TextFormatterAttributeName.foregroundColorAttributeName.rawValue)] =
				foreground
		}
		if let background {
			result[IRCFormattingAttribute.backgroundColor] = background
			result[NSAttributedString.Key(TextFormatterAttributeName.backgroundColorAttributeName.rawValue)] =
				background
		}
		let drawnForeground = foreground.flatMap(mapColor) ?? defaultColor
		let drawnBackground = background.flatMap(mapColor)
		if runAttributes[IRCFormattingAttribute.reverse] != nil {
			/* Display only, and no attribute key is added for it: what is read
			 back out of a selection keeps the colours the text names. */
			let colors = TranscriptReverseColors.resolve(
				foreground: drawnForeground ?? .textColor,
				background: drawnBackground,
				isReversed: true,
				fallbackBackground: .textBackgroundColor
			)
			result[.foregroundColor] = colors.foreground
			result[.backgroundColor] = colors.background
		} else {
			result[.foregroundColor] = drawnForeground
			result[.backgroundColor] = drawnBackground
		}
		return result.compactMapValues { $0 }
	}

	/// A parsed colour as a view's text storage carries it: a palette index
	/// stays a number, and hexadecimal channels become the `NSColor` the
	/// formatting menu and the wire encoder read.
	private static func drawable(_ parsed: Any) -> Any {
		(parsed as? MircColorChannels)?.color ?? parsed
	}

	/// The colour a formatting run carries, whether it named a palette index or
	/// an `NSColor` of its own.
	nonisolated static func mapColor(_ color: Any) -> NSColor? { // nonisolated: pure
		if let color = color as? NSColor {
			return color
		}
		if let color = color as? NSNumber {
			return MircColorPalette.mapColorCode(color.uintValue)
		}
		return nil
	}
}

/** The bridge every view outside the transcript reaches for.

 The renderer is the transcript's, so the bridge to it lives here rather than in
 the protocol layer, which must not depend on how a line is presented. */
extension NSString {
	/// Main-actor: it reads a setting the main actor owns and it renders
	/// with `NSFont`/`NSColor`, which is what every caller hands it anyway.
	func attributedString(
		withIRCFormatting preferredFont: NSFont,
		preferredFontColor: NSColor?,
		honorFormattingSetting formattingSetting: Bool
	) -> NSAttributedString? {
		if formattingSetting, SettingsKeys.Messages.removeAllFormatting.value {
			var attributes: [NSAttributedString.Key: Any] = [.font: preferredFont]
			attributes[.foregroundColor] = preferredFontColor
			return NSAttributedString(string: stripIRCEffects, attributes: attributes)
		}

		return TranscriptFormattedText.render(
			self as String,
			with: TranscriptFormattingAttributes(
				preferredFont: preferredFont,
				preferredFontColor: preferredFontColor
			)
		)
	}

	func attributedString(
		withIRCFormatting preferredFont: NSFont,
		preferredFontColor: NSColor?
	) -> NSAttributedString? {
		attributedString(
			withIRCFormatting: preferredFont,
			preferredFontColor: preferredFontColor,
			honorFormattingSetting: false
		)
	}
}
