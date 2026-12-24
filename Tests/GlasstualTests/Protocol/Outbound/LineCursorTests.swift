// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
struct TextWrapBoundsTests {
	/// The search window start was computed in unsigned arithmetic, so a
	/// result shorter than the distance underflowed into a large-negative
	/// NSRange location and raised an uncatchable NSRangeException.
	@Test(arguments: [0, 1, 5, 25, 26, 40])
	func wrappingAShortResultDoesNotRaise(_ length: Int) {
		var string = String(repeating: "a", count: length)

		#expect(string.wrapIRCTextFormatterResult(with: 0, maxDistance: 26) == UInt(bitPattern: NSNotFound))
	}

	@Test
	func aZeroDistanceIsRefusedRatherThanTrapping() {
		var string = "hello world"

		#expect(string.wrapIRCTextFormatterResult(with: 0, maxDistance: 0) == UInt(bitPattern: NSNotFound))
	}

	@Test
	func wrappingTrimsBackToTheLastSpace() {
		var string = "hello there world"

		#expect(string.wrapIRCTextFormatterResult(with: 0, maxDistance: 26) == 6)
		#expect(string == "hello there")
	}

	@Test
	func aSpaceBeforeTheMinimumIndexIsNotUsed() {
		var string = "hello world"

		#expect(string.wrapIRCTextFormatterResult(with: 8, maxDistance: 26) == UInt(bitPattern: NSNotFound))
		#expect(string == "hello world")
	}
}

@MainActor
struct LineSplittingProgressTests {
	/// A long server-assigned hostmask plus a long channel name pushes the
	/// minimum length past the maximum, and the splitter then consumed
	/// nothing while the callers looped until the string was empty.
	@Test(.timeLimit(.minutes(1)))
	func splittingMakesProgressWhenTheBudgetIsAlreadyExhausted() {
		let session = TestServerSession()
		session.identity.hostmask = String(repeating: "h", count: 400)

		let channelName = "#" + String(repeating: "c", count: 300)
		var cursor = LineCursor(NSAttributedString(string: "hello world"))

		var iterations = 0

		while cursor.isEmpty == false, iterations < 100 {
			_ = cursor.nextLine(forTarget: channelName, on: session, with: .privateMessage)
			iterations += 1
		}

		#expect(cursor.isEmpty)
		#expect(iterations == 10)
	}

	@Test
	func splittingStillConsumesTheWholeLineWithAnOrdinaryBudget() {
		let session = TestServerSession()
		session.identity.hostmask = "nick!user@host"

		var cursor = LineCursor(NSAttributedString(string: "hello world"))
		let message = cursor.nextLine(forTarget: "#channel", on: session, with: .privateMessage)

		#expect(message == "hello world")
		#expect(cursor.isEmpty)
	}
}

@MainActor
struct LineCursorBreakSpaceTests {
	private static let text = Array(repeating: "wordy", count: 120).joined(separator: " ")

	private func pieces(keepingBreakSpace: Bool, cursorOverText text: String = text) -> [String] {
		let session = TestServerSession()
		session.identity.hostmask = "nick!user@host"
		var cursor = LineCursor(NSAttributedString(string: text), keepsBreakSpace: keepingBreakSpace)
		var result: [String] = []
		while let piece = cursor.nextLine(forTarget: "#channel", on: session, with: .privateMessage) {
			result.append(piece)
		}
		return result
	}

	@Test
	func continuationLinesDoNotStartWithASpace() {
		let lines = pieces(keepingBreakSpace: false)

		#expect(lines.count > 1)
		#expect(lines.allSatisfy { $0.hasPrefix(" ") == false })
		#expect(lines.joined(separator: " ") == Self.text)
	}

	@Test
	func concatenationKeepsTheBreakSpace() {
		let lines = pieces(keepingBreakSpace: true)

		#expect(lines.count > 1)
		#expect(lines.joined() == Self.text)
	}

	@Test
	func theFirstLinesLeadingSpaceIsKept() {
		#expect(pieces(keepingBreakSpace: false, cursorOverText: " hi").first == " hi")
	}

	/// DCC chat, private replies and per-line sends all go through this cursor.
	@Test
	func outboundTextCursorSharesTheBehaviour() {
		let session = TestServerSession()
		session.identity.hostmask = "nick!user@host"
		var cursor = OutboundTextCursor(NSAttributedString(string: Self.text))
		var lines: [String] = []
		while let line = cursor.next(for: "#channel", on: session, as: .privateMessage) {
			lines.append(line)
		}

		#expect(lines.count > 1)
		#expect(lines.allSatisfy { $0.hasPrefix(" ") == false })
	}
}
