// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

// AppKit: IRC formatting is applied to attributed strings as fonts and colours.
import AppKit
import CocoaExtensions
import Foundation
import IRCProtocol

private func appendControlCharacter(_ character: unichar, to string: inout String) {
	guard let scalar = Unicode.Scalar(character) else {
		return
	}

	string.unicodeScalars.append(scalar)
}

func monospaceFontMatching(_ baseFont: NSFont?) -> NSFont {
	let pointSize = baseFont?.pointSize ?? 0
	let monospaceFont = NSFont.monospacedSystemFont(ofSize: pointSize, weight: .regular)
	let traits = (baseFont?.fontDescriptor.symbolicTraits ?? [])
		.intersection([.bold, .italic])

	guard !traits.isEmpty else {
		return monospaceFont
	}

	let descriptor = monospaceFont.fontDescriptor.withSymbolicTraits(traits)

	return NSFont(descriptor: descriptor, size: pointSize) ?? monospaceFont
}

/// One formatting run as it goes out on the wire: the control character it is
/// written with, the value that follows it, and how many bytes the pair costs.
struct TextFormatterEffect {
	let type: TextFormatterEffectKind
	let value: String?
	let controlCharacter: unichar
	let length: UInt

	init?(effect type: TextFormatterEffectKind, withValue value: Any? = nil) {
		var controlCharacter: unichar = 0
		var valueLength: UInt = 0
		var valueOut: String?

		switch type {
		case .none:
			break
		case .bold:
			controlCharacter = TextFormatterControlCharacter.bold
			valueLength = 2
		case .italic:
			controlCharacter = TextFormatterControlCharacter.italic
			valueLength = 2
		case .monospace:
			controlCharacter = TextFormatterControlCharacter.monospace
			valueLength = 2
		case .strikethrough:
			controlCharacter = TextFormatterControlCharacter.strikethrough
			valueLength = 2
		case .underline:
			controlCharacter = TextFormatterControlCharacter.underline
			valueLength = 2
		case .foregroundColor, .backgroundColor:
			if let color = value as? NSColor {
				controlCharacter = TextFormatterControlCharacter.colorHex
				valueOut = String((color.hexadecimalString as NSString).substring(from: 1))
			} else if let number = value as? NSNumber {
				controlCharacter = TextFormatterControlCharacter.colorDigit
				valueOut = number.twoDigitString
			}

			guard let resolvedValue = valueOut else {
				return nil
			}

			if type == .foregroundColor {
				valueLength = UInt(resolvedValue.utf8.count) + 2
			} else {
				valueLength = UInt(resolvedValue.utf8.count) + 1
			}
		default:
			return nil
		}

		self.type = type
		self.controlCharacter = controlCharacter
		self.value = valueOut
		length = valueLength
	}

	func appendToStart(of string: inout String) {
		if type == .backgroundColor {
			string += ",\(value ?? "")"

			return
		}

		appendControlCharacter(controlCharacter, to: &string)

		if let value {
			string += value
		}
	}

	func appendToEnd(of string: inout String) {
		if type == .backgroundColor {
			return
		}

		appendControlCharacter(controlCharacter, to: &string)
	}
}

final class TextFormatterEffects {
	private(set) var effects: [TextFormatterEffect] = []
	private(set) var maximumLength: UInt = 0

	init(attributes: [NSAttributedString.Key: Any]) {
		setup(with: attributes)
	}

	private func setup(with attributes: [NSAttributedString.Key: Any]) {
		var maximumLength: UInt = 0
		var effects: [TextFormatterEffect] = []
		effects.reserveCapacity(7)

		let foregroundColor = TextFormatterEffect(
			effect: .foregroundColor,
			withValue: attributes[formatterKey(.foregroundColorAttributeName)]
		)
		let backgroundColor = TextFormatterEffect(
			effect: .backgroundColor,
			withValue: attributes[formatterKey(.backgroundColorAttributeName)]
		)

		if let foregroundColor {
			effects.append(foregroundColor)
			maximumLength += foregroundColor.length

			/* Background must follow foreground, and both values must use the
			 same control character (digit vs hex). */
			if let backgroundColor, foregroundColor.controlCharacter == backgroundColor.controlCharacter {
				effects.append(backgroundColor)
				maximumLength += backgroundColor.length
			}
		}

		func appendBooleanEffect(_ type: TextFormatterEffectKind, key: TextFormatterAttributeName) {
			guard formatterFlag(key, in: attributes), let effect = TextFormatterEffect(effect: type) else {
				return
			}

			effects.append(effect)
			maximumLength += effect.length
		}

		appendBooleanEffect(.bold, key: TextFormatterAttributeName.boldAttributeName)
		appendBooleanEffect(.italic, key: TextFormatterAttributeName.italicAttributeName)
		appendBooleanEffect(.monospace, key: TextFormatterAttributeName.monospaceAttributeName)
		appendBooleanEffect(.strikethrough, key: TextFormatterAttributeName.strikethroughAttributeName)
		appendBooleanEffect(.underline, key: TextFormatterAttributeName.underlineAttributeName)

		self.effects = effects
		self.maximumLength = maximumLength
	}

	/** What has to go between the text written so far and the text that follows
	 it, so that a colour code at the end of `written` stays as it is.

	 A colour code is read as long as it goes on: `123` behind the `\u{03}` that
	 closes a run would be read as colour 12 and a 3, and `,5` behind `\u{03}04`
	 as a background. Bold switched on and off again draws nothing and ends the
	 code. */
	static func separator(between written: String, and next: String) -> String {
		let units = Array(written.utf16.suffix(longestColorCodeLength))

		guard let start = units.lastIndex(where: { unit in
			unit == TextFormatterControlCharacter.colorDigit || unit == TextFormatterControlCharacter.colorHex
		}) else {
			return ""
		}

		func lengthRead(from units: some Sequence<UInt16>) -> Int {
			(String(decoding: Array(units), as: UTF16.self) as NSString)
				.colorComponents(ofCharacter: Array(units)[0], startingAt: 0)
				.charactersConsumed
		}

		let code = units[start...]
		let extended = Array(code) + next.utf16.prefix(longestColorCodeLength)

		guard lengthRead(from: code) == code.count, lengthRead(from: extended) > code.count else {
			return ""
		}

		return "\u{02}\u{02}"
	}

	/// A hexadecimal foreground and background with the control character and
	/// the comma.
	private static let longestColorCodeLength = 14

	func appendToStart(of string: inout String) {
		for effect in effects {
			effect.appendToStart(of: &string)
		}
	}

	func appendToEnd(of string: inout String) {
		for effect in effects.reversed() {
			effect.appendToEnd(of: &string)
		}
	}
}

extension NSAttributedString {
	var stringFormattedForIRC: String {
		let string = string as NSString
		var result = ""
		let fullRange = NSRange(location: 0, length: length)

		enumerateAttributes(in: fullRange, options: []) { attributes, effectiveRange, _ in
			let formatters = TextFormatterEffects(attributes: attributes)
			let text = string.substring(with: effectiveRange)

			formatters.appendToStart(of: &result)
			result.append(TextFormatterEffects.separator(between: result, and: text))
			result.append(text)
			formatters.appendToEnd(of: &result)
		}

		return result
	}
}
