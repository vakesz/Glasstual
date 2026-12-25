// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

// AppKit: IRC formatting is applied to attributed strings as fonts and colours.
import AppKit
import Foundation
import IRCProtocol

enum TextFormatterEffectKind: Int, Sendable {
	case none
	case bold
	case italic
	case monospace
	case strikethrough
	case underline
	case foregroundColor
	case backgroundColor
	case spoiler
}

/// The marks the formatting menu leaves on text a person is composing, which
/// ``TextFormatterEffects`` turns into control codes when it is sent.
/// ``IRCFormattingAttribute`` marks received text.
nonisolated struct TextFormatterAttributeName: RawRepresentable, Hashable, Sendable {
	let rawValue: String

	static let boldAttributeName = Self(rawValue: "IRCTextFormatterBoldAttributeName")
	static let italicAttributeName = Self(rawValue: "IRCTextFormatterItalicAttributeName")
	static let monospaceAttributeName = Self(rawValue: "IRCTextFormatterMonospaceAttributeName")
	static let strikethroughAttributeName = Self(rawValue: "IRCTextFormatterStrikethroughAttributeName")
	static let underlineAttributeName = Self(rawValue: "IRCTextFormatterUnderlineAttributeName")
	static let foregroundColorAttributeName = Self(rawValue: "IRCTextFormatterForegroundColorAttributeName")
	static let backgroundColorAttributeName = Self(rawValue: "IRCTextFormatterBackgroundColorAttributeName")
	static let spoilerAttributeName = Self(rawValue: "IRCTextFormatterSpoilerAttributeName")
}

func formatterKey(_ name: TextFormatterAttributeName) -> NSAttributedString.Key {
	NSAttributedString.Key(name.rawValue)
}

/** Whether a formatting flag is set on an attribute run.

 An attribute set by this application is a `Bool`; one that came back out of an
 archive or a pasteboard is the `NSNumber` the archive wrote, so both read as
 the flag they stand for. */
func formatterFlag(
	_ name: TextFormatterAttributeName,
	in attributes: [NSAttributedString.Key: Any]
) -> Bool {
	switch attributes[formatterKey(name)] {
	case let value as Bool: value
	case let value as NSNumber: value.boolValue
	default: false
	}
}

private func formatterColorIsValid(_ value: Any?) -> Bool {
	if let colorCode = (value as? NSNumber)?.intValue {
		return (0 ... TextFormatterColor.maximumPaletteIndex).contains(colorCode)
	}
	return value is NSColor
}

private func formatterEffectIsSet(
	_ effect: TextFormatterEffectKind,
	in attributes: [NSAttributedString.Key: Any]
) -> Bool {
	switch effect {
	case .none:
		false
	case .bold:
		formatterFlag(.boldAttributeName, in: attributes)
	case .italic:
		formatterFlag(.italicAttributeName, in: attributes)
	case .monospace:
		formatterFlag(.monospaceAttributeName, in: attributes)
	case .strikethrough:
		formatterFlag(.strikethroughAttributeName, in: attributes)
	case .underline:
		formatterFlag(.underlineAttributeName, in: attributes)
	case .foregroundColor:
		formatterColorIsValid(attributes[formatterKey(.foregroundColorAttributeName)])
	case .backgroundColor:
		formatterColorIsValid(attributes[formatterKey(.backgroundColorAttributeName)])
	case .spoiler:
		formatterFlag(.spoilerAttributeName, in: attributes)
	}
}

extension NSAttributedString {
	func ircFormatterAttributeSet(inRange effect: TextFormatterEffectKind, range limitRange: NSRange) -> Bool {
		var returnValue = false

		enumerateAttributes(in: limitRange, options: []) { attributes, _, stop in
			if formatterEffectIsSet(effect, in: attributes) {
				returnValue = true
				stop.pointee = true
			}
		}

		return returnValue
	}
}
