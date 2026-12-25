// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("IRC colour control codes")
struct MircColorCodeTests {
	/** mIRC's 99 is "no colour", not colour ninety-nine.

	 `\u{3}04,99` names a foreground and takes the background away. Reading 99
	 as an out-of-range palette index dropped it, and dropping it left whatever
	 background the previous code had set: red text kept the last line's yellow
	 behind it for the rest of the message. */
	@Test("A background of 99 clears the background rather than leaving it")
	func background99ClearsTheBackground() {
		let components = ("\u{3}04,99" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 0
		)

		#expect(components.foreground == .color(.palette(4)))
		#expect(components.background == .reset)
		#expect(components.charactersConsumed == 6)
	}

	@Test("A foreground of 99 clears the foreground and says nothing about the background")
	func foreground99ClearsOnlyTheForeground() {
		let components = ("\u{3}99" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 0
		)

		#expect(components.foreground == .reset)
		#expect(components.background == .unchanged)
		#expect(components.charactersConsumed == 3)
	}

	@Test("A foreground on its own leaves the background in force")
	func foregroundAloneLeavesTheBackgroundAlone() {
		let components = ("\u{3}04text" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 0
		)

		#expect(components.foreground == .color(.palette(4)))
		#expect(components.background == .unchanged)
		#expect(components.charactersConsumed == 3)
	}

	/// A control character with nothing readable behind it is mIRC's "colour
	/// off": both halves go. A comma with no digits in front of it is text.
	@Test("A colour code with no digits clears both halves and consumes only itself")
	func bareColourCodesClearBothHalves() {
		let bare = ("\u{3}" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 0
		)

		#expect(bare.foreground == .reset)
		#expect(bare.background == .reset)
		#expect(bare.charactersConsumed == 1)

		let comma = ("\u{3}," as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 0
		)

		#expect(comma.foreground == .reset)
		#expect(comma.background == .reset)
		#expect(comma.charactersConsumed == 1)

		let shortHex = ("\u{4}0F" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorHex,
			startingAt: 0
		)

		#expect(shortHex.foreground == .reset)
		#expect(shortHex.background == .reset)
		#expect(shortHex.charactersConsumed == 1)
	}

	@Test("A hexadecimal code reads both halves as channels")
	func hexadecimalCodeReadsBothHalves() {
		let components = ("\u{4}FF8000,000102" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorHex,
			startingAt: 0
		)

		#expect(components.foreground == .color(.rgb(MircColorChannels(
			red: 1, green: Double(0x80) / 0xFF, blue: 0
		))))
		#expect(components.background == .color(.rgb(MircColorChannels(
			red: 0, green: Double(1) / 0xFF, blue: Double(2) / 0xFF
		))))
		#expect(components.charactersConsumed == 14)
	}

	/// A public entry point answers about a range it does not have. It used to
	/// carry a `precondition`, so a caller's arithmetic slip crashed the app.
	@Test("A start past the end of the string reads nothing instead of trapping")
	func startPastTheEndReadsNothing() {
		let components = ("\u{3}04" as NSString).colorComponents(
			ofCharacter: TextFormatterControlCharacter.colorDigit,
			startingAt: 99
		)

		#expect(components.foreground == .unchanged)
		#expect(components.background == .unchanged)
		#expect(components.charactersConsumed == 0)
	}
}
