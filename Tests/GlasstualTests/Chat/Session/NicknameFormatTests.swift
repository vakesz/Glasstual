// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Nickname formatting")
struct NicknameFormatTests {
	@Test("Nickname formatting keeps the mode marker and pads in UTF-16 units")
	func nicknameFormattingPreservesMarkersAndUTF16Padding() {
		#expect(
			NicknameFormat.apply("alice", modeSymbol: "@", format: "[%@%8n] %%")
				== "[@alice   ] %"
		)
		#expect(
			NicknameFormat.apply("🦊", modeSymbol: "", format: "%3n") == "🦊 "
		)
		#expect(
			NicknameFormat.apply("bob", modeSymbol: "+", format: "%-5n%@") == "  bob+"
		)
	}

	/// `scanInt()` yields Int.min for this format, and `abs(Int.min)` traps.
	@Test("An extreme negative padding width does not trap")
	func extremeNegativePaddingDoesNotTrap() {
		let formatted = NicknameFormat.apply(
			"nick",
			modeSymbol: "@",
			format: "%-9223372036854775808n"
		)

		#expect(formatted.hasSuffix("nick"))
	}

	/// The format is user input. A `%` that names nothing is dropped along with
	/// its width, and a width is clamped to 256.
	@Test("Odd formats read as written", arguments: [
		("%@%n:", "@alice:"),
		("", ""),
		("%", ""),
		("%%", "%"),
		("%%%", "%"),
		("a%", "a"),
		("%x", "x"),
		("%5x", "x"),
		("%-x", "-x"),
		("%+5n", "alice"),
		("%-5n%@", "alice@"),
		("%05n", "alice"),
		("%-0n", "alice"),
		("%3@|%n", "@  |alice"),
		("100%", "100"),
		("%n%n", "alicealice"),
		("%12", ""),
		("%-", "-"),
		("é%4nü", "éaliceü"),
		("%5%", "%    "),
		("%300n", "alice" + String(repeating: " ", count: 251)),
		("%-300@", String(repeating: " ", count: 255) + "@"),
		("%9223372036854775807n", "alice" + String(repeating: " ", count: 251)),
		("%99999999999999999999999n", "alice" + String(repeating: " ", count: 251)),
		("%-99999999999999999999999n", String(repeating: " ", count: 251) + "alice"),
	] as [(String, String)])
	func oddFormatsReadAsWritten(_ format: String, _ expected: String) {
		#expect(NicknameFormat.apply("alice", modeSymbol: "@", format: format) == expected)
	}

	@Test("A changed format is not served from the previous parse")
	func changedFormatIsReparsed() {
		#expect(NicknameFormat.apply("a", modeSymbol: "", format: "<%n>") == "<a>")
		#expect(NicknameFormat.apply("a", modeSymbol: "", format: "[%n]") == "[a]")
		#expect(NicknameFormat.apply("a", modeSymbol: "", format: "<%n>") == "<a>")
	}
}
