// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import IRCProtocol

/** Editing an attributed string's IRC formatting.

 The write half of the ``TextFormatterAttributeName`` attributes that
 ``TextFormatterEffects`` reads back when a line is cut for the wire: the
 formatting menu sets them on text a person is still typing and asks
 ``NSAttributedString/ircFormatterAttributeSet(inRange:range:)`` what is set.
 Both halves reach for `NSFont` and `NSColor`, so AppKit does not separate them
 either. */
extension NSMutableAttributedString {
	private func addIRCFontTrait(
		_ trait: NSFontTraitMask,
		formatterAttribute: TextFormatterAttributeName,
		baseFont: NSFont?,
		range: NSRange
	) {
		guard let baseFont else {
			return
		}

		let font = if baseFont.hasTrait(trait) {
			baseFont
		} else {
			NSFontManager.shared.convert(baseFont, toHaveTrait: trait)
		}

		addAttribute(formatterKey(formatterAttribute), value: true, range: range)
		addAttribute(.font, value: font, range: range)
	}

	private func addIRCColor(
		_ value: Any?,
		formatterAttribute: TextFormatterAttributeName,
		appKitAttribute: NSAttributedString.Key,
		range: NSRange
	) {
		if let colorCode = (value as? NSNumber)?.intValue,
		   (0 ... TextFormatterColor.maximumPaletteIndex).contains(colorCode)
		{
			addAttribute(formatterKey(formatterAttribute), value: colorCode, range: range)
			addAttribute(appKitAttribute, value: MircColorPalette.mapColorCode(UInt(colorCode)), range: range)
		} else if let color = value as? NSColor {
			addAttribute(formatterKey(formatterAttribute), value: color, range: range)
			addAttribute(appKitAttribute, value: color, range: range)
		}
	}

	private func applyIRCFormatterAttribute(
		_ effect: TextFormatterEffectKind,
		value: Any?,
		attributes: [NSAttributedString.Key: Any],
		range: NSRange
	) {
		let baseFont = attributes[.font] as? NSFont

		switch effect {
		case .none:
			break
		case .bold:
			addIRCFontTrait(
				.boldFontMask,
				formatterAttribute: .boldAttributeName,
				baseFont: baseFont,
				range: range
			)
		case .italic:
			addIRCFontTrait(
				.italicFontMask,
				formatterAttribute: .italicAttributeName,
				baseFont: baseFont,
				range: range
			)
		case .monospace:
			addAttribute(formatterKey(.monospaceAttributeName), value: true, range: range)
			addAttribute(.font, value: monospaceFontMatching(baseFont), range: range)
		case .underline:
			addAttribute(formatterKey(.underlineAttributeName), value: true, range: range)
			addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
		case .strikethrough:
			addAttribute(formatterKey(.strikethroughAttributeName), value: true, range: range)
			addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
		case .foregroundColor:
			addIRCColor(
				value,
				formatterAttribute: .foregroundColorAttributeName,
				appKitAttribute: .foregroundColor,
				range: range
			)
		case .backgroundColor:
			addIRCColor(
				value,
				formatterAttribute: .backgroundColorAttributeName,
				appKitAttribute: .backgroundColor,
				range: range
			)
		case .spoiler:
			if let value {
				addAttribute(formatterKey(.spoilerAttributeName), value: value, range: range)
			}
		}
	}

	/// Sets the font of every run in `limitRange` to `baseFont`, plus the bold,
	/// italic and monospace its formatting attributes ask for.
	func setIRCBaseFont(_ baseFont: NSFont, range limitRange: NSRange) {
		enumerateAttributes(in: limitRange, options: .reverse) { attributes, effectiveRange, _ in
			var font = baseFont

			if formatterFlag(.boldAttributeName, in: attributes) {
				font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
			}
			if formatterFlag(.italicAttributeName, in: attributes) {
				font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
			}
			if formatterFlag(.monospaceAttributeName, in: attributes) {
				font = monospaceFontMatching(font)
			}

			addAttribute(.font, value: font, range: effectiveRange)
		}
	}

	/// Clears a trait effect. The attribute is what goes out on the wire, so it
	/// goes even where the font has no face for the trait to take away.
	private func removeIRCFontTrait(
		_ trait: NSFontTraitMask,
		formatterAttribute: TextFormatterAttributeName,
		baseFont: NSFont?,
		range: NSRange
	) {
		removeAttribute(formatterKey(formatterAttribute), range: range)

		if let baseFont, baseFont.hasTrait(trait) {
			addAttribute(.font, value: NSFontManager.shared.convert(baseFont, toNotHaveTrait: trait), range: range)
		}
	}

	func setIRCFormatterAttribute(
		_ effect: TextFormatterEffectKind,
		value: Any?,
		range limitRange: NSRange
	) {
		enumerateAttributes(in: limitRange, options: .reverse) { attributes, effectiveRange, _ in
			applyIRCFormatterAttribute(effect, value: value, attributes: attributes, range: effectiveRange)
		}
	}

	func removeIRCFormatterAttribute(_ effect: TextFormatterEffectKind, range limitRange: NSRange) {
		enumerateAttributes(in: limitRange, options: .reverse) { attributes, effectiveRange, _ in
			/* Only the two trait effects need a font: a run without one still
			 has its underline, strikethrough, colours and spoiler removed. */
			let baseFont = attributes[.font] as? NSFont

			switch effect {
			case .none:
				break
			case .bold:
				removeIRCFontTrait(
					.boldFontMask,
					formatterAttribute: .boldAttributeName,
					baseFont: baseFont,
					range: effectiveRange
				)
			case .italic:
				removeIRCFontTrait(
					.italicFontMask,
					formatterAttribute: .italicAttributeName,
					baseFont: baseFont,
					range: effectiveRange
				)
			case .monospace:
				removeAttribute(.font, range: effectiveRange)
				removeAttribute(
					formatterKey(TextFormatterAttributeName.monospaceAttributeName), range: effectiveRange
				)
			case .underline:
				removeAttribute(.underlineStyle, range: effectiveRange)
				removeAttribute(
					formatterKey(TextFormatterAttributeName.underlineAttributeName), range: effectiveRange
				)
			case .strikethrough:
				removeAttribute(.strikethroughStyle, range: effectiveRange)
				removeAttribute(
					formatterKey(TextFormatterAttributeName.strikethroughAttributeName), range: effectiveRange
				)
			case .foregroundColor:
				removeAttribute(.foregroundColor, range: effectiveRange)
				removeAttribute(
					formatterKey(TextFormatterAttributeName.foregroundColorAttributeName), range: effectiveRange
				)
			case .backgroundColor:
				removeAttribute(.backgroundColor, range: effectiveRange)
				removeAttribute(
					formatterKey(TextFormatterAttributeName.backgroundColorAttributeName), range: effectiveRange
				)
			case .spoiler:
				removeAttribute(formatterKey(TextFormatterAttributeName.spoilerAttributeName), range: effectiveRange)
			}
		}
	}
}
