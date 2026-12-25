// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** Text another person wrote about themselves, held to one short, visible line.

 IRC formatting, control and bidirectional characters, invisible and tag
 characters, stacked combining marks and runs of spaces go, and the rest is
 cut with an ellipsis. */
nonisolated enum VisibleLine {
	/// Combining marks kept on one character.
	static let maximumCombiningMarks = 3
	/// Joiners kept in one character: enough for the longest standard emoji.
	private static let maximumJoiners = 4

	/** The line `text` draws as, at most `maximumLength` characters long, or
	 `nil` when nothing visible is left of it.

	 `keepsJoiners` leaves the joiners inside a character, which emoji sequences
	 are made of. A name that is compared with other names goes without them. */
	static func make(from text: String, maximumLength: Int, keepsJoiners: Bool) -> String? {
		let line = ControlCharacterDisposition.singleLine((text as NSString).stripIRCEffects)
		var visible = ""
		var previousWasSpace = true

		for character in line {
			let drawn = visiblePart(of: character, keepsJoiners: keepsJoiners)
			guard drawn.isEmpty == false else { continue }

			let isSpace = drawn.allSatisfy(\.isWhitespace)
			if isSpace, previousWasSpace {
				continue
			}
			visible += isSpace ? " " : drawn
			previousWasSpace = isSpace
		}

		visible = trimmingTrailingSpace(visible)
		guard visible.isEmpty == false else { return nil }
		guard visible.count > maximumLength else { return visible }

		return trimmingTrailingSpace(String(visible.prefix(maximumLength - 1))) + "…"
	}

	/// `character` without the scalars that are never drawn. Empty when
	/// nothing visible is left of it.
	private static func visiblePart(of character: Character, keepsJoiners: Bool) -> String {
		var scalars = String.UnicodeScalarView()
		var marks = 0
		var joiners = 0
		var hasBase = false

		for scalar in character.unicodeScalars {
			if scalar.properties.isJoinControl, keepsJoiners, hasBase, joiners < maximumJoiners {
				joiners += 1
				scalars.append(scalar)
				continue
			}

			if ControlCharacterDisposition.isInvisibleInDisplayName(scalar) {
				continue
			}

			switch scalar.properties.generalCategory {
			case .nonspacingMark, .enclosingMark, .spacingMark:
				guard hasBase, marks < maximumCombiningMarks else { continue }
				marks += 1
			default:
				hasBase = true
			}

			scalars.append(scalar)
		}

		return hasBase ? String(scalars) : ""
	}

	private static func trimmingTrailingSpace(_ text: String) -> String {
		var text = text
		while text.last?.isWhitespace == true {
			text.removeLast()
		}
		return text
	}
}
