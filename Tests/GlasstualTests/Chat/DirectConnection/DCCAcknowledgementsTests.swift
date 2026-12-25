// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@Suite("DCC acknowledgements")
struct DCCAcknowledgementsTests {
	private static let gibibyte: UInt64 = 1 << 30

	/// A 64-bit count, which some clients write in place of the 32-bit one.
	private static func wideAcknowledgement(for byteCount: UInt64) -> Data {
		DCCTransfer.acknowledgement(for: byteCount >> 32) + DCCTransfer.acknowledgement(for: byteCount)
	}

	@Test("Words are read across split and joined packets, and past the 32-bit wrap")
	func framing() {
		let offset = UInt64(UInt32.max) - 3
		let size = offset + 8
		var acknowledgements = DCCAcknowledgements(offset: offset, offeredSize: size)
		let words = DCCTransfer.acknowledgement(for: offset + 4) + DCCTransfer.acknowledgement(for: size)

		acknowledgements.append(Data(words.prefix(1)), submitted: size)
		#expect(acknowledgements.hasPartialWord)
		#expect(acknowledgements.acknowledged == offset)

		acknowledgements.append(Data(words.dropFirst().prefix(5)), submitted: size)
		#expect(acknowledgements.acknowledged == offset + 4)
		#expect(acknowledgements.isComplete == false)

		acknowledgements.append(Data(words.suffix(2)), submitted: size)
		#expect(acknowledgements.isComplete)
		#expect(acknowledgements.hasPartialWord == false)
	}

	@Test("64-bit counts complete a file larger than 4 GiB, and not before its end")
	func wideCounts() {
		let size = 5 * Self.gibibyte
		var acknowledgements = DCCAcknowledgements(offset: 0, offeredSize: size)
		for received in stride(from: Self.gibibyte, through: size, by: Int(Self.gibibyte)) {
			#expect(acknowledgements.isComplete == false)
			acknowledgements.append(Self.wideAcknowledgement(for: received), submitted: received)
			#expect(acknowledgements.acknowledged == received)
		}
		#expect(acknowledgements.isComplete)
	}

	@Test("A client that counts from zero after a resume is understood")
	func countsFromTheOffset() {
		var acknowledgements = DCCAcknowledgements(offset: 1000, offeredSize: 5000)
		acknowledgements.append(DCCTransfer.acknowledgement(for: 200), submitted: 5000)
		#expect(acknowledgements.acknowledged == 1200)
		acknowledgements.append(DCCTransfer.acknowledgement(for: 4000), submitted: 5000)
		#expect(acknowledgements.isComplete)
	}

	@Test("The upper half of a 64-bit count is not taken for a count from the resume offset")
	func wideCountAfterAResume() {
		let offset = 4 * Self.gibibyte + 1000
		var acknowledgements = DCCAcknowledgements(offset: offset, offeredSize: offset + 5000)
		acknowledgements.append(Self.wideAcknowledgement(for: offset + 200), submitted: offset + 5000)
		#expect(acknowledgements.acknowledged == offset + 200)
	}

	@Test("A count that went backwards, or past what was sent, changes nothing", arguments: [UInt64(99), 151, 1000])
	func nonsense(byteCount: UInt64) {
		var acknowledgements = DCCAcknowledgements(offset: 0, offeredSize: 200)
		acknowledgements.append(DCCTransfer.acknowledgement(for: 100), submitted: 150)
		acknowledgements.append(DCCTransfer.acknowledgement(for: byteCount), submitted: 150)
		#expect(acknowledgements.acknowledged == 100)
		#expect(acknowledgements.isComplete == false)
	}
}
