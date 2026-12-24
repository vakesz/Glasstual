// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
@testable import Glasstual
import Testing

@MainActor
@Suite("Splitting formatted lines")
struct FormattedLineSplittingTests {
	/// Removes the bold and digit-colour control codes this test's attributes
	/// inject, leaving the source text the line was cut from.
	private func stripControlCharacters(from line: String) -> String {
		var result = ""
		var scalars = Array(line.unicodeScalars)[...]

		while let scalar = scalars.popFirst() {
			switch scalar.value {
			case UInt32(TextFormatterControlCharacter.bold), UInt32(TextFormatterControlCharacter.terminator):
				continue
			case UInt32(TextFormatterControlCharacter.colorDigit):
				scalars = droppingColorArguments(from: scalars)
			default:
				result.unicodeScalars.append(scalar)
			}
		}

		return result
	}

	/// A digit colour is up to two digits, optionally followed by a comma and
	/// up to two more for the background.
	private func droppingColorArguments(
		from scalars: ArraySlice<Unicode.Scalar>
	) -> ArraySlice<Unicode.Scalar> {
		var scalars = droppingDigits(from: scalars, limit: 2)

		guard scalars.first == "," else { return scalars }

		scalars = scalars.dropFirst()

		return droppingDigits(from: scalars, limit: 2)
	}

	private func droppingDigits(
		from scalars: ArraySlice<Unicode.Scalar>,
		limit: Int
	) -> ArraySlice<Unicode.Scalar> {
		var scalars = scalars
		var dropped = 0

		while dropped < limit, let scalar = scalars.first, scalar.value >= 0x30, scalar.value <= 0x39 {
			scalars = scalars.dropFirst()
			dropped += 1
		}

		return scalars
	}

	/// Every length of the plain lead-in puts the separator at another distance
	/// from the end of the line, the exact limit among them.
	@Test("A line cut around a colour separator stays inside the limit and loses nothing")
	func separatorsAreChargedToTheLine() {
		let session = TestServerSession()
		let budget = LineBudget.forMessage(
			toTarget: "#test", on: session, lineType: .privateMessage, encoding: String.Encoding.utf8.rawValue
		)

		for leadIn in 380 ... 460 {
			let source = NSMutableAttributedString(string: String(repeating: "a", count: leadIn))
			source.append(NSAttributedString(string: "red"))
			source.setIRCFormatterAttribute(.foregroundColor, value: 4, range: NSRange(location: leadIn, length: 3))
			source.append(NSAttributedString(string: String(repeating: "7", count: 60)))

			var cursor = LineCursor(source, keepsBreakSpace: true)
			var text = ""
			while let line = cursor.nextLine(forTarget: "#test", on: session, with: .privateMessage) {
				#expect(budget.fits(line.utf8.count), "lead-in \(leadIn)")
				text += FormattingParser.parse(line).string
			}

			#expect(text == source.string, "lead-in \(leadIn)")
		}
	}

	@Test("Wrapping deletes back to the nearest whitespace inside the maximum distance")
	func wrapHelperDeletesBackToWhitespaceInsideMaxDistance() {
		var string = "aaaa bbbb cccc dddd eeee ffff gggg hhhh iiii"
		let deleted = string.wrapIRCTextFormatterResult(with: 0, maxDistance: 25)

		#expect(deleted != UInt(bitPattern: NSNotFound))
		#expect(string.hasPrefix("aaaa bbbb cccc dddd eeee ffff gggg hhhh"))
		#expect(string.contains("iiii") == false)
		#expect(string.hasSuffix(" ") == false)
	}

	@Test("A long channel message is truncated and reports the range it consumed")
	func channelFormattingTruncatesLongMessagesAndReportsEffectiveRange() {
		let session = TestServerSession()
		let payload = String(repeating: "abcdefghij ", count: 73).prefix(800)
		let string = NSAttributedString(string: String(payload))
		var effectiveRange = NSRange(location: NSNotFound, length: 0)

		let formatted = string.stringFormatted(
			forTarget: "#test",
			on: session,
			with: .privateMessage,
			effectiveRange: &effectiveRange
		)

		#expect(formatted.isEmpty == false)
		#expect(formatted.utf16.count < payload.utf16.count)
		#expect(effectiveRange.location == 0)
		#expect(effectiveRange.length > 0)
		#expect(effectiveRange.length < payload.utf16.count)
	}

	/** What `nextLine` relies on to terminate: each line consumes a prefix, the
	 cursor never grows, and the lines together account for every character. A
	 pass that consumed nothing would loop forever. */
	@Test("The lines together consume every character exactly once")
	func linesConsumeEveryCharacterExactlyOnce() {
		let session = TestServerSession()
		let payload = String(String(repeating: "word ", count: 160).prefix(800))
		var cursor = LineCursor(NSAttributedString(string: payload), keepsBreakSpace: true)
		let payloadLength = cursor.length

		#expect(payloadLength == (payload as NSString).length)

		var consumed = 0
		while true {
			let before = cursor.length
			guard cursor.nextLine(forTarget: "#test", on: session, with: .notice) != nil else {
				break
			}
			let after = cursor.length

			#expect(after < before, "a line that consumes nothing never ends the message")
			consumed += before - after
		}

		#expect(consumed == payloadLength)
		#expect(cursor.isEmpty)
	}

	/** The same guarantee for a message that carries formatting.

	 A wrap is measured against the formatted result, which holds the control
	 codes the attributes injected, while the cursor advances through the plain
	 source. Mixing the two coordinate systems made a long formatted line
	 repeat a few words at the seam, or lose them. */
	@Test("A formatted message splits without duplicating or dropping text")
	func formattedLinesReassembleIntoTheSource() {
		let session = TestServerSession()
		let words = (0 ..< 240).map { "word\($0)" }.joined(separator: " ")
		let text = NSMutableAttributedString(string: words)
		let bold = formatterKey(TextFormatterAttributeName.boldAttributeName)
		let foreground = formatterKey(TextFormatterAttributeName.foregroundColorAttributeName)

		/* Short alternating runs, so an attribute boundary — and the control
		 codes that come with it — falls inside every wrapped line. */
		var location = 0
		var runIndex = 0
		while location < text.length {
			let length = min(31, text.length - location)
			let range = NSRange(location: location, length: length)

			if runIndex.isMultiple(of: 2) {
				text.addAttribute(bold, value: true, range: range)
			} else {
				text.addAttribute(foreground, value: NSNumber(value: 4), range: range)
			}

			location += length
			runIndex += 1
		}

		var cursor = LineCursor(text, keepsBreakSpace: true)
		var reassembled = ""

		while true {
			let before = cursor.length
			guard let line = cursor.nextLine(forTarget: "#test", on: session, with: .privateMessage) else {
				break
			}
			#expect(cursor.length < before, "a line that consumes nothing never ends the message")
			reassembled += stripControlCharacters(from: line)
		}

		#expect(cursor.isEmpty)
		/* A wrap hands the space it broke at back to the next line, so nothing
		 is lost and nothing is repeated: the lines are the source, in order. */
		#expect(reassembled == words)
	}

	/** A zero-width joiner sequence is one emoji and has to travel as one.

	 `rangeOfComposedCharacterSequence` stops at the joiner, so a wrap could
	 fall between the halves of a family and send two unrelated people. */
	@Test("A line never breaks inside a zero-width joiner sequence")
	func linesDoNotSplitJoinedEmoji() {
		let session = TestServerSession()
		let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
		let payload = String(repeating: "\(family) ", count: 60)
		var cursor = LineCursor(NSAttributedString(string: payload), keepsBreakSpace: true)
		var reassembled = ""

		while true {
			let before = cursor.length
			guard let line = cursor.nextLine(forTarget: "#test", on: session, with: .privateMessage) else {
				break
			}

			#expect(cursor.length < before, "a line that consumes nothing never ends the message")
			#expect(line.unicodeScalars.last != "\u{200D}")
			#expect(line.unicodeScalars.first != "\u{200D}")
			reassembled += line
		}

		#expect(cursor.isEmpty)
		#expect(reassembled == payload)
	}

	/** A colour code the person typed is one token too.

	 Split between the control character and its digits, the digits arrive on
	 the next line as text: the reader sees a stray "04" where a colour was. */
	@Test("A line never breaks between a colour code and its digits")
	func linesDoNotSplitColourCodes() {
		let session = TestServerSession()
		let payload = String(repeating: "\u{3}04word\u{3} ", count: 120)
		var cursor = LineCursor(NSAttributedString(string: payload), keepsBreakSpace: true)
		var reassembled = ""

		while true {
			let before = cursor.length
			guard let line = cursor.nextLine(forTarget: "#test", on: session, with: .privateMessage) else {
				break
			}

			#expect(cursor.length < before, "a line that consumes nothing never ends the message")
			#expect(endsMidColourCode(line) == false)
			reassembled += line
		}

		#expect(cursor.isEmpty)
		#expect(reassembled == payload)
	}

	/// Whether `line` ends part-way through one of the two-digit colour codes
	/// the test above wrote: the control character reached the wire with one of
	/// its two digits, and the other one arrives on the next line as text. A
	/// control character followed by anything that is not a digit — the space the
	/// payload puts after it — carries no argument and is whole.
	private func endsMidColourCode(_ line: String) -> Bool {
		let scalars = Array(line.unicodeScalars)

		guard let index = scalars.lastIndex(where: { $0.value == UInt32(TextFormatterControlCharacter.colorDigit) })
		else {
			return false
		}

		let arguments = scalars[scalars.index(after: index)...]

		return arguments.count == 1 && arguments.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
	}

	/** The wrap may only take back what the caller can re-queue.

	 It truncated the line unconditionally and gave the characters back only
	 when the caller could account for them; past that point the text left the
	 line being sent and nothing ever sent it. */
	@Test("Wrapping declines rather than truncate more than the caller can re-queue")
	func wrapDeclinesWhenItCannotGiveTheCharactersBack() {
		var string = "aaaa bbbb cccc dddd eeee ffff gggg hhhh iiii"
		let unchanged = string

		#expect(
			string.wrapIRCTextFormatterResult(with: 0, maxDistance: 25, maximumGiveBack: 2)
				== UInt(bitPattern: NSNotFound)
		)
		#expect(string == unchanged)

		#expect(string.wrapIRCTextFormatterResult(with: 0, maxDistance: 25, maximumGiveBack: 5) == 5)
		#expect(string.hasSuffix("hhhh"))
	}
}
