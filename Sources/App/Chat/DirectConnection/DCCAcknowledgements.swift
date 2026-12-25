// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the receiver of a file says it has.

 DCC SEND acknowledges with the receiver's running total as a 32-bit
 network-order count, which wraps every 4 GiB. Clients differ in the details:
 some count from zero after a resume, and some write 64-bit counts. A word that
 fits none of these is ignored, because the count only decides whether the
 transfer is complete and a healthy send is not worth stopping for it. */
nonisolated struct DCCAcknowledgements {
	/// How far into the file the receiver says it has got.
	private(set) var acknowledged: UInt64
	/// Whether any word made sense, which tells a receiver that acknowledges
	/// from one that never does.
	private(set) var hasUnderstoodWord = false

	private let offset: UInt64
	private let offeredSize: UInt64
	/// Where the receiver counts from: the start of the file, or the offset
	/// the transfer resumed at.
	private var countingBase: UInt64 = 0
	private var pending: [UInt8] = []

	init(offset: UInt64, offeredSize: UInt64) {
		acknowledged = offset
		self.offset = offset
		self.offeredSize = offeredSize
	}

	/// The receiver has the whole file.
	var isComplete: Bool {
		hasUnderstoodWord && acknowledged == offeredSize
	}

	/// The receiver stopped in the middle of a word.
	var hasPartialWord: Bool {
		pending.isEmpty == false
	}

	/// Reads the bytes the receiver sent, given how much of the file it has
	/// been sent. It cannot have more than that.
	mutating func append(_ data: Data, submitted: UInt64) {
		for byte in data {
			pending.append(byte)
			guard pending.count == 4 else { continue }
			let word = pending.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
			pending.removeAll(keepingCapacity: true)
			read(word, submitted: submitted)
		}
	}

	private mutating func read(_ word: UInt32, submitted: UInt64) {
		guard acknowledged <= submitted else { return }

		// The nearest count at or past the last one whose low 32 bits are `word`.
		let counted = UInt32(truncatingIfNeeded: acknowledged - countingBase)
		let advance = UInt64(word &- counted)
		if advance <= submitted - acknowledged {
			acknowledged += advance
			hasUnderstoodWord = true
			return
		}

		guard acknowledged == offset, countingBase != offset, couldCountFromOffset(word),
		      word > 0, UInt64(word) <= submitted - offset
		else { return }
		countingBase = offset
		acknowledged = offset + UInt64(word)
		hasUnderstoodWord = true
	}

	/// Whether `word` is a count from the resume offset rather than the upper
	/// half of a 64-bit count, which is as small as the file's own upper half.
	private func couldCountFromOffset(_ word: UInt32) -> Bool {
		offeredSize <= UInt64(UInt32.max) || UInt64(word) > offeredSize >> 32
	}
}
