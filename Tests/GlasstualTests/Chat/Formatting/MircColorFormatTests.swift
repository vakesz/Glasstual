// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("IRC colour and formatting")
struct MircColorFormatTests {
	@Test("A boolean effect opens and closes with the same control character")
	func booleanEffectsUseMatchingOpenAndCloseCharacters() throws {
		let bold = try #require(TextFormatterEffect(effect: .bold))
		let italic = try #require(TextFormatterEffect(effect: .italic))
		let monospace = try #require(TextFormatterEffect(effect: .monospace))
		let strike = try #require(TextFormatterEffect(effect: .strikethrough))
		let underline = try #require(TextFormatterEffect(effect: .underline))

		#expect(bold.controlCharacter == TextFormatterControlCharacter.bold)
		#expect(italic.controlCharacter == TextFormatterControlCharacter.italic)
		#expect(monospace.controlCharacter == TextFormatterControlCharacter.monospace)
		#expect(strike.controlCharacter == TextFormatterControlCharacter.strikethrough)
		#expect(underline.controlCharacter == TextFormatterControlCharacter.underline)
		#expect(bold.length == 2)
		#expect(bold.value == nil)

		var buffer = ""
		bold.appendToStart(of: &buffer)
		buffer.append("x")
		bold.appendToEnd(of: &buffer)

		#expect(buffer.count == 3)
		#expect(controlCharacter(at: 0, in: buffer) == TextFormatterControlCharacter.bold)
		#expect(controlCharacter(at: 2, in: buffer) == TextFormatterControlCharacter.bold)
	}

	@Test("Spoiler is an alias, so it never becomes an effect of its own")
	func spoilerIsAnAliasAndDoesNotCreateAnEffect() {
		#expect(TextFormatterEffect(effect: .spoiler) == nil)
		#expect(TextFormatterEffect(effect: .spoiler, withValue: true) == nil)
	}

	@Test("Digit and hex colours encode their value, and a background needs a foreground")
	func digitAndHexColorsEncodeValuesAndBackgroundNeedsMatchingForeground() throws {
		let digitForeground = try #require(
			TextFormatterEffect(effect: .foregroundColor, withValue: 4)
		)
		let hexForeground = try #require(
			TextFormatterEffect(effect: .foregroundColor, withValue: NSColor.red)
		)
		let backgroundOnly = TextFormatterEffect(effect: .backgroundColor, withValue: 4)

		#expect(digitForeground.controlCharacter == TextFormatterControlCharacter.colorDigit)
		#expect(digitForeground.value == "04")
		#expect(digitForeground.length == 4)
		#expect(hexForeground.controlCharacter == TextFormatterControlCharacter.colorHex)
		#expect(hexForeground.value?.count == 6)
		#expect(backgroundOnly != nil)

		let digitPair: [NSAttributedString.Key: Any] = [
			formatterKey(.foregroundColorAttributeName): 4,
			formatterKey(.backgroundColorAttributeName): 14,
		]
		let matching = TextFormatterEffects(attributes: digitPair)

		#expect(matching.effects.count == 2)
		#expect(matching.maximumLength == 7)

		let mismatched: [NSAttributedString.Key: Any] = [
			formatterKey(.foregroundColorAttributeName): 4,
			formatterKey(.backgroundColorAttributeName): NSColor.blue,
		]
		let onlyForeground = TextFormatterEffects(attributes: mismatched)

		#expect(onlyForeground.effects.count == 1)

		let backgroundAlone: [NSAttributedString.Key: Any] = [
			formatterKey(.backgroundColorAttributeName): 4,
		]

		#expect(TextFormatterEffects(attributes: backgroundAlone).effects.isEmpty)
	}

	@Test("A formatted segment is wrapped in the control characters it was given")
	func stringFormattedForIRCWrapsSegmentsWithControlCharacters() {
		let string = NSMutableAttributedString(
			string: "hello",
			attributes: [.font: NSFont.systemFont(ofSize: 13)]
		)
		string.setIRCFormatterAttribute(.bold, value: true, range: NSRange(location: 0, length: string.length))
		string.setIRCFormatterAttribute(.italic, value: true, range: NSRange(location: 0, length: string.length))

		let formatted = string.stringFormattedForIRC

		#expect(string.ircFormatterAttributeSet(
			inRange: .bold,
			range: NSRange(location: 0, length: string.length)
		))
		#expect(string.ircFormatterAttributeSet(
			inRange: .italic,
			range: NSRange(location: 0, length: string.length)
		))
		#expect(controlCharacter(at: 0, in: formatted) == TextFormatterControlCharacter.bold)
		#expect(controlCharacter(at: 1, in: formatted) == TextFormatterControlCharacter.italic)
		#expect((formatted as NSString).substring(with: NSRange(location: 2, length: 5)) == "hello")
		#expect(controlCharacter(at: 7, in: formatted) == TextFormatterControlCharacter.italic)
		#expect(controlCharacter(at: 8, in: formatted) == TextFormatterControlCharacter.bold)
	}

	@Test("A colour attribute is only set for a valid code, and an NSColor is accepted")
	func colorAttributeSetRequiresValidCodesAndNSColorIsAccepted() {
		let string = NSMutableAttributedString(
			string: "hi",
			attributes: [.font: NSFont.systemFont(ofSize: 13)]
		)

		string.setIRCFormatterAttribute(.foregroundColor, value: 99, range: NSRange(location: 0, length: string.length))

		#expect(string.ircFormatterAttributeSet(
			inRange: .foregroundColor,
			range: NSRange(location: 0, length: string.length)
		) == false)

		string.setIRCFormatterAttribute(.foregroundColor, value: 12, range: NSRange(location: 0, length: string.length))

		#expect(string.ircFormatterAttributeSet(
			inRange: .foregroundColor,
			range: NSRange(location: 0, length: string.length)
		))

		string.setIRCFormatterAttribute(
			.backgroundColor,
			value: NSColor.black,
			range: NSRange(location: 0, length: string.length)
		)

		#expect(string.ircFormatterAttributeSet(
			inRange: .backgroundColor,
			range: NSRange(location: 0, length: string.length)
		))
	}

	@Test("Removing bold clears both the formatter attribute and the font trait")
	func removingBoldClearsFormatterAndTrait() {
		let string = NSMutableAttributedString(
			string: "bold",
			attributes: [.font: NSFont.systemFont(ofSize: 13)]
		)
		string.setIRCFormatterAttribute(.bold, value: true, range: NSRange(location: 0, length: string.length))

		#expect(string.ircFormatterAttributeSet(
			inRange: .bold,
			range: NSRange(location: 0, length: string.length)
		))

		string.removeIRCFormatterAttribute(.bold, range: NSRange(location: 0, length: string.length))

		#expect(string.ircFormatterAttributeSet(
			inRange: .bold,
			range: NSRange(location: 0, length: string.length)
		) == false)
	}

	private static func colored(_ text: String, _ color: Any, in string: NSMutableAttributedString) {
		string.append(NSAttributedString(string: text))
		string.setIRCFormatterAttribute(
			.foregroundColor, value: color, range: NSRange(location: string.length - text.utf16.count, length: text.utf16.count)
		)
	}

	/// The text and the foreground of each run, as a receiver reads them.
	private func readBack(_ wire: String) -> [String] {
		let parsed = FormattingParser.parse(wire)
		var runs: [String] = []
		parsed.enumerateAttribute(
			IRCFormattingAttribute.foregroundColor, in: NSRange(location: 0, length: parsed.length)
		) { color, range, _ in
			runs.append((color == nil ? "plain:" : "coloured:") + (parsed.string as NSString).substring(with: range))
		}
		return runs
	}

	/// A receiver reads digits and commas behind a colour code as part of it.
	@Test("Text that would extend a colour code is kept apart from it")
	func textBehindAColourCodeSurvives() {
		let digits = NSMutableAttributedString()
		Self.colored("red", 4, in: digits)
		digits.append(NSAttributedString(string: "123 plain"))
		#expect(digits.stringFormattedForIRC == "\u{03}04red\u{03}\u{02}\u{02}123 plain")
		#expect(readBack(digits.stringFormattedForIRC) == ["coloured:red", "plain:123 plain"])

		let comma = NSMutableAttributedString()
		Self.colored(",5 apples", 4, in: comma)
		#expect(comma.stringFormattedForIRC == "\u{03}04\u{02}\u{02},5 apples\u{03}")
		#expect(readBack(comma.stringFormattedForIRC) == ["coloured:,5 apples"])

		let hexadecimal = NSMutableAttributedString()
		Self.colored("red", NSColor.red, in: hexadecimal)
		hexadecimal.append(NSAttributedString(string: "facade x"))
		#expect(readBack(hexadecimal.stringFormattedForIRC) == ["coloured:red", "plain:facade x"])
	}

	@Test("Nothing is inserted where the text cannot extend the code", arguments: [
		("\u{03}", " 1"), ("\u{03}04", "123"), ("\u{03}04", ", 5"), ("\u{03}04,05", "6"), ("\u{04}", "facad"),
		("\u{04}FF0000", ",abc"), ("\u{03}04\u{02}", ",5"), ("1", "2"), ("", "1"), ("\u{03}", ""),
	])
	func noSeparatorWhereNoneIsNeeded(_ written: String, _ next: String) {
		#expect(TextFormatterEffects.separator(between: written, and: next).isEmpty)
	}

	@Test("Bold is removed from text whose font no longer shows it")
	func boldIsRemovableAfterMonospace() {
		let range = NSRange(location: 0, length: 3)
		let base = NSFont.systemFont(ofSize: 13)
		let string = NSMutableAttributedString(string: "abc", attributes: [.font: base])

		string.setIRCFormatterAttribute(.bold, value: true, range: range)
		string.setIRCFormatterAttribute(.monospace, value: true, range: range)
		string.removeIRCFormatterAttribute(.monospace, range: range)
		string.setIRCBaseFont(base, range: range)
		#expect((string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.hasTrait(.boldFontMask) == true)

		string.addAttribute(.font, value: base, range: range)
		string.removeIRCFormatterAttribute(.bold, range: range)
		#expect(string.ircFormatterAttributeSet(inRange: .bold, range: range) == false)
		#expect(string.stringFormattedForIRC == "abc")
	}

	@Test("Setting the base font leaves a run with no formatting plain")
	func baseFontKeepsPlainRunsPlain() {
		let base = NSFont.systemFont(ofSize: 13)
		let string = NSMutableAttributedString(string: "ab", attributes: [.font: NSFont.systemFont(ofSize: 20)])
		string.setIRCFormatterAttribute(.bold, value: true, range: NSRange(location: 0, length: 1))

		string.setIRCBaseFont(base, range: NSRange(location: 0, length: 2))

		#expect((string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.hasTrait(.boldFontMask) == true)
		#expect(string.attribute(.font, at: 1, effectiveRange: nil) as? NSFont == base)
	}

	/// Clearing the foreground used to remove `.backgroundColor`, so the text
	/// stayed coloured on screen while the colour stopped going out on the wire
	/// and an unrelated background was wiped.
	@Test("Removing the foreground colour leaves the background colour alone")
	func removingForegroundColorKeepsBackgroundColor() {
		let range = NSRange(location: 0, length: 5)
		let string = NSMutableAttributedString(
			string: "color",
			attributes: [.font: NSFont.systemFont(ofSize: 13)]
		)
		string.setIRCFormatterAttribute(.foregroundColor, value: NSColor.red, range: range)
		string.setIRCFormatterAttribute(.backgroundColor, value: NSColor.blue, range: range)

		string.removeIRCFormatterAttribute(.foregroundColor, range: range)

		#expect(string.ircFormatterAttributeSet(inRange: .foregroundColor, range: range) == false)
		#expect(string.ircFormatterAttributeSet(inRange: .backgroundColor, range: range))
		#expect(string.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
		#expect(string.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor == .blue)
	}

	/// The whole run used to be skipped when it carried no font, so effects that
	/// do not need one were never removed.
	@Test("Effects that need no font are removed from a run that has none")
	func removingUnderlineWorksWithoutAFont() {
		let range = NSRange(location: 0, length: 4)
		let string = NSMutableAttributedString(string: "line")
		string.setIRCFormatterAttribute(.underline, value: true, range: range)

		#expect(string.ircFormatterAttributeSet(inRange: .underline, range: range))

		string.removeIRCFormatterAttribute(.underline, range: range)

		#expect(string.ircFormatterAttributeSet(inRange: .underline, range: range) == false)
		#expect(string.attribute(.underlineStyle, at: 0, effectiveRange: nil) == nil)
	}

	@Test("A complete control sequence is removed by both formatting entry points")
	func bothEntryPointsRemoveCompleteControlSequences() {
		let formatted = "\u{02}bold\u{02} \u{03}04,12palette \u{04}A1B2C3,001122hex\u{0F}"
		let expected = "bold palette hex"

		#expect(TextFormatting.removingControlCodes(from: formatted) == expected)
		#expect((formatted as NSString).stripIRCEffects == expected)
	}

	@Test("A malformed colour separator is left in the text")
	func malformedColorSeparatorsAndUnicodeArePreserved() {
		#expect(TextFormatting.removingControlCodes(from: "\u{03}04,text") == ",text")
		#expect(TextFormatting.removingControlCodes(from: "\u{04}AABBCC,no") == ",no")
		#expect(TextFormatting.removingControlCodes(from: "\u{03},plain 😀") == ",plain 😀")
	}

	private func controlCharacter(at index: Int, in string: String) -> unichar {
		(string as NSString).character(at: index)
	}
}
