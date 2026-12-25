// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

private let truncationWrapMaxDistance = 25

/// U+200D. A composed character sequence stops at one, so a family or a
/// profession emoji is several sequences that must not be told apart.
private let zeroWidthJoiner: unichar = 0x200D

/** The smallest run at `location` that a line break must not fall inside.

 `rangeOfComposedCharacterSequence(at:)` alone is not that run. It stops at a
 zero-width joiner, and wrapping there makes two or three unrelated emoji out of
 one. It also knows nothing about mIRC codes, and a `\u{3}` that ends one line
 leaves its digits to read as text on the next. */
private func unbreakableUnitRange(in string: NSString, at location: Int) -> NSRange {
	let length = string.length
	let character = string.character(at: location)

	if character == TextFormatterControlCharacter.colorDigit ||
		character == TextFormatterControlCharacter.colorHex
	{
		let consumed = string.colorComponents(
			ofCharacter: character,
			startingAt: UInt(location)
		).charactersConsumed

		return NSRange(location: location, length: min(max(consumed, 1), length - location))
	}

	let range = string.rangeOfComposedCharacterSequence(at: location)
	var end = range.location + range.length

	while end < length, string.character(at: end) == zeroWidthJoiner {
		end += 1

		guard end < length else {
			break
		}

		let joined = string.rangeOfComposedCharacterSequence(at: end)
		end = joined.location + joined.length
	}

	return NSRange(location: range.location, length: end - range.location)
}

extension NSAttributedString {
	func stringFormatted(
		forTarget targetName: String,
		on session: ServerSession,
		with lineType: ChatLineKind,
		effectiveRange: NSRangePointer?
	) -> String {
		let encoding = session.effectivePrimaryEncoding
		var budget = LineBudget.forMessage(
			toTarget: targetName,
			on: session,
			lineType: lineType,
			encoding: encoding.rawValue
		)

		let string = string as NSString
		var result = ""

		var deletionLength: UInt = 0
		var consumedAnyCharacter = false
		var limitRange = NSRange(location: 0, length: string.length)

		while limitRange.length > 0 {
			var breakLoopAfterAppend = false
			var segmentRange = NSRange()

			let attributes = attributes(
				at: limitRange.location,
				longestEffectiveRange: &segmentRange,
				in: limitRange
			)
			let formatters = TextFormatterEffects(attributes: attributes)
			let formattersLength = formatters.maximumLength

			var openedResult = result
			formatters.appendToStart(of: &openedResult)
			let separator = TextFormatterEffects.separator(
				between: openedResult,
				and: string.substring(with: segmentRange)
			)
			let framingLength = Int(formattersLength) + separator.utf8.count

			if segmentRange.location > 0, budget.fits(framingLength + 2) == false {
				break
			}

			budget.charge(framingLength)
			result = openedResult + separator

			/* Where this segment's own characters start in `result`.

			 `deletionLength` counts UTF-16 units of the plain source; `result`
			 also holds the control codes the formatters injected, so the two
			 run at different offsets. Everything appended from here to the end
			 of the segment is copied from the source verbatim, which is what
			 lets a wrap inside this window be measured in either. */
			let segmentResultLocation = result.utf16.count

			var i = 0

			while i < segmentRange.length {
				let characterIndex = segmentRange.location + i
				let characterRange = unbreakableUnitRange(in: string, at: characterIndex)
				let character = string.substring(with: characterRange)
				var characterSize = (character as NSString).lengthOfBytes(using: encoding.rawValue)

				if characterSize == 0 {
					characterSize = characterRange.length
				}

				budget.charge(characterSize)

				if budget.isOverBudget {
					if consumedAnyCharacter {
						/* The floor is in `result`'s coordinates, so the wrap
						 cannot back past this segment's first character. Held
						 there, the units it removed from `result` are exactly
						 the source units it gave back — and `deletionLength` is
						 the ceiling on how many it may remove, because a unit
						 taken off `result` that is not given back here is a
						 character the caller believes it sent and never will.
						 The wrap declines rather than truncate past it. */
						let indexDifference = result.wrapIRCTextFormatterResult(
							with: UInt(segmentResultLocation),
							maxDistance: UInt(truncationWrapMaxDistance),
							maximumGiveBack: deletionLength
						)

						if indexDifference != UInt(bitPattern: NSNotFound) {
							deletionLength -= indexDifference
						}
					} else {
						// A server-assigned hostmask plus a long target name
						// can push the minimum length past the maximum. Consume
						// the character anyway: the callers loop until the
						// string is empty, and consuming nothing never ends.
						deletionLength += UInt(characterRange.length)
						result.append(character)
					}

					breakLoopAfterAppend = true

					break
				}

				consumedAnyCharacter = true
				deletionLength += UInt(characterRange.length)
				i += characterRange.length
				result.append(character)
			}

			formatters.appendToEnd(of: &result)

			if breakLoopAfterAppend {
				break
			}

			let segmentRangeNewLength = string.length - Int(deletionLength)

			if segmentRangeNewLength <= 0 {
				break
			}

			limitRange = NSRange(location: Int(deletionLength), length: segmentRangeNewLength)
		}

		if let effectiveRange {
			effectiveRange.pointee = NSRange(location: 0, length: Int(deletionLength))
		}

		return result
	}
}

nonisolated extension String { // nonisolated: pure
	/** Breaks the tail of a formatted line at a space rather than mid-word.

	 Truncates this string back to the last space within `maxDistance` UTF-16
	 units of its end and answers how many units went; `NSNotFound` when there is
	 no space to break at, in which case the string is left alone.

	 `maximumGiveBack` is how many units the caller can hand back to the queue.
	 Truncating more than that drops text: the characters leave the line being
	 sent while the caller still counts them as consumed, so nothing ever sends
	 them. Past that ceiling the wrap declines and the line goes out unwrapped,
	 which re-queues the tail instead of losing it. */
	mutating func wrapIRCTextFormatterResult(
		with minimumIndex: UInt,
		maxDistance: UInt,
		maximumGiveBack: UInt = .max
	) -> UInt {
		let text = self as NSString
		let selfLength = text.length
		let distance = Int(clamping: maxDistance)

		// The window is the tail of the string. Its start is computed in signed
		// arithmetic, because a result shorter than the distance would underflow
		// and an NSRange outside the string raises an uncatchable exception.
		guard distance > 0, selfLength > 0 else {
			return UInt(bitPattern: NSNotFound)
		}

		let searchStart = max(0, selfLength - 1 - distance)
		let searchLength = min(distance, selfLength - searchStart)

		guard searchLength > 0 else {
			return UInt(bitPattern: NSNotFound)
		}

		let searchRange = NSRange(location: searchStart, length: searchLength)
		let spaceRange = text.rangeOfCharacter(
			from: .whitespaces,
			options: .backwards,
			range: searchRange
		)

		if spaceRange.location == NSNotFound || spaceRange.location < Int(minimumIndex) {
			return UInt(bitPattern: NSNotFound)
		}

		let indexDifference = selfLength - spaceRange.location

		guard UInt(indexDifference) <= maximumGiveBack else {
			return UInt(bitPattern: NSNotFound)
		}

		self = text.substring(to: spaceRange.location)

		return UInt(indexDifference)
	}
}
