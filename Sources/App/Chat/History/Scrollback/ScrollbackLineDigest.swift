// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation

/** A fixed-width stand-in for a string the index only ever compares for
 equality: a message identifier, or a line's timestamp, nickname and body.

 A 128-bit SHA-256 prefix replaces the text it would otherwise keep a second
 copy of. Each kind of input is hashed under its own domain byte, and a
 nickname is length-prefixed, so no two inputs can be split a different way to
 produce the same digest. */
nonisolated struct LineDigest: Hashable, Sendable {
	private enum Domain: UInt8 {
		case messageIdentifier = 1
		case fallback = 2
		case event = 3
	}

	private let high: UInt64
	private let low: UInt64

	/// Stored where a contribution carries no digest; a flag says it is absent.
	static let placeholder = LineDigest(high: 0, low: 0)

	private init(high: UInt64, low: UInt64) {
		self.high = high
		self.low = low
	}

	private init(domain: Domain, _ feed: (inout SHA256) -> Void) {
		var hasher = SHA256()
		withUnsafeBytes(of: domain.rawValue) { hasher.update(bufferPointer: $0) }
		feed(&hasher)
		var high: UInt64 = 0
		var low: UInt64 = 0
		for (index, byte) in hasher.finalize().prefix(16).enumerated() {
			if index < 8 {
				high = high << 8 | UInt64(byte)
			} else {
				low = low << 8 | UInt64(byte)
			}
		}
		self.init(high: high, low: low)
	}

	/// Compared by UTF-8 bytes, as `MessageIdentifierKey` compares.
	static func messageIdentifier(_ identifier: String) -> Self {
		var identifier = identifier
		return Self(domain: .messageIdentifier) { hasher in
			identifier.withUTF8 { hasher.update(bufferPointer: UnsafeRawBufferPointer($0)) }
		}
	}

	static func fallback(milliseconds: Int64, nickname: String, messageBody: String) -> Self {
		var nickname = nickname
		var messageBody = messageBody
		return Self(domain: .fallback) { hasher in
			withUnsafeBytes(of: milliseconds.littleEndian) { hasher.update(bufferPointer: $0) }
			nickname.withUTF8 { bytes in
				withUnsafeBytes(of: UInt64(bytes.count).littleEndian) { hasher.update(bufferPointer: $0) }
				hasher.update(bufferPointer: UnsafeRawBufferPointer(bytes))
			}
			messageBody.withUTF8 { hasher.update(bufferPointer: UnsafeRawBufferPointer($0)) }
		}
	}

	/// An event line, by its time, its kind and its subject.
	static func event(milliseconds: Int64, kind: ChatLineKind, subject: String) -> Self {
		var subject = subject
		return Self(domain: .event) { hasher in
			withUnsafeBytes(of: milliseconds.littleEndian) { hasher.update(bufferPointer: $0) }
			withUnsafeBytes(of: UInt64(kind.rawValue).littleEndian) { hasher.update(bufferPointer: $0) }
			subject.withUTF8 { hasher.update(bufferPointer: UnsafeRawBufferPointer($0)) }
		}
	}
}

/** What names a stored line in the index.

 A line identifier minted by this app is four hex digits, a dash and twelve
 more — 17 bytes, which Swift keeps on the heap — so it is packed into one
 integer. Anything else, such as an identifier an older store minted, is kept
 as it is. Only the canonical upper-case spelling packs, so two different
 strings never share a key. */
nonisolated enum LineKey: Hashable, Sendable {
	case packed(UInt64)
	case text(String)

	init(_ identifier: String) {
		var value: UInt64 = 0
		var digits = 0
		for (offset, byte) in identifier.utf8.enumerated() {
			if offset == 4 {
				guard byte == 0x2D else {
					self = .text(identifier)
					return
				}
				continue
			}
			guard digits < 16, let nibble = Self.nibble(byte) else {
				self = .text(identifier)
				return
			}
			value = value << 4 | nibble
			digits += 1
		}
		self = digits == 16 && identifier.utf8.count == 17 ? .packed(value) : .text(identifier)
	}

	private static func nibble(_ byte: UInt8) -> UInt64? {
		switch byte {
		case 0x30 ... 0x39: UInt64(byte - 0x30)
		case 0x41 ... 0x46: UInt64(byte - 0x41 + 10)
		default: nil
		}
	}
}
