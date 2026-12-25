// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A pack an XDCC bot offers, as one line of text described it.
public nonisolated struct XDCCPackReference: Hashable, Sendable {
	/// The bot to ask for the pack.
	public let bot: String
	public let pack: Int
	/// The file name, when the line gave one. Display only until compared
	/// after sanitizing.
	public let filename: String?
}

/** Recognises the packs XDCC listings and announcements name in
 formatting-stripped text.

 Two shapes are recognised, which between them cover iroffer and
 iroffer-dinoex listings and the announcers channels run:

 - A listing line, `#12  5x [1.2G] Some.File.mkv`, whose bot is the line's
   sender.
 - An instruction anywhere in the line, `/msg Bot xdcc send #12`, whose bot is
   the nickname it names. A double-quoted name elsewhere in the line is taken
   as the file name.

 Nothing is ever acted on here: a recognised pack only becomes something the
 user can choose to request. Lines longer than ``maximumLength`` are not
 read, pack numbers outside ``packRange`` are not packs, and a bot name has to
 be a plausible nickname. */
public nonisolated enum XDCCAnnouncementParser {
	static let maximumLength = 512
	public static let packRange = 1 ... 999_999

	public static func parse(_ plainText: String, sender: String?) -> XDCCPackReference? {
		guard plainText.unicodeScalars.count <= maximumLength else { return nil }
		let scalars = Array(plainText.unicodeScalars)

		if let sender, isPlausibleBotName(sender), let pack = listingLine(scalars, bot: sender) {
			return pack
		}
		return instruction(in: scalars)
	}

	/** Whether `name` could be a bot to message.

	 It must be a nickname in RFC 2812's ASCII grammar: a letter or one of
	 `[]\\`_^{|}` first, then those, digits and `-`. That keeps `/msg -flag`
	 and `/msg #channel` from being read as bots, and keeps a name in someone's
	 line from passing for a bot it only looks like: `Ваbot` with a Cyrillic
	 `В` and `а` is another nickname, and a pack request would go to it. */
	public static func isPlausibleBotName(_ name: String) -> Bool {
		guard let first = name.unicodeScalars.first,
		      Hostmask.isValidNickname(name),
		      name.unicodeScalars.count <= 64,
		      isNicknameLead(first)
		else { return false }
		return name.unicodeScalars.allSatisfy { isNicknameLead($0) || $0.isASCIIDigitScalar || $0 == "-" }
	}

	private static func isNicknameLead(_ scalar: Unicode.Scalar) -> Bool {
		("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || "[]\\`_^{|}".unicodeScalars.contains(scalar)
	}

	// MARK: - Listing lines

	private static func listingLine(_ scalars: [Unicode.Scalar], bot: String) -> XDCCPackReference? {
		var cursor = XDCCScanner(scalars)
		cursor.skipWhitespace()
		guard cursor.take("#"), let pack = cursor.number(maximumDigits: 6), packRange.contains(pack),
		      cursor.skipWhitespace() > 0,
		      cursor.number(maximumDigits: 9) != nil, cursor.takeCaseInsensitive("x"),
		      cursor.skipWhitespace() > 0,
		      cursor.take("["), takeSize(&cursor), cursor.take("]"),
		      cursor.skipWhitespace() > 0
		else { return nil }

		let filename = cursor.rest.trimmingCharacters(in: .whitespaces)
		guard filename.isEmpty == false else { return nil }
		return XDCCPackReference(bot: bot, pack: pack, filename: filename)
	}

	/// Takes `1.2G`, `700M`, `<1K`, `1,024 KiB` and the like, with the spaces a
	/// bot pads the brackets with. The size is what tells a listing line from
	/// other bracketed text.
	private static func takeSize(_ cursor: inout XDCCScanner) -> Bool {
		cursor.skipWhitespace()
		_ = cursor.take("<")
		let digits = cursor.span { $0.isASCIIDigitScalar || $0 == "." || $0 == "," }
		guard digits.unicodeScalars.first?.isASCIIDigitScalar == true else { return false }
		cursor.skipWhitespace()
		let unit = cursor.span { "KMGTkmgtiIbB".unicodeScalars.contains($0) }
		guard unit.count <= 3 else { return false }
		cursor.skipWhitespace()
		return true
	}

	// MARK: - Instructions

	private static func instruction(in scalars: [Unicode.Scalar]) -> XDCCPackReference? {
		let lowered = scalars.map { $0.isASCII ? Unicode.Scalar(UInt8(ascii: $0).lowercasedASCII) : $0 }
		var start = 0
		while let found = find(Array("/msg".unicodeScalars), in: lowered, from: start) {
			start = found + 1
			var cursor = XDCCScanner(scalars, at: found + 4)
			guard cursor.skipWhitespace() > 0 else { continue }
			let bot = cursor.span { $0.properties.isWhitespace == false }
			guard isPlausibleBotName(bot), cursor.skipWhitespace() > 0,
			      cursor.takeCaseInsensitive("xdcc"), cursor.skipWhitespace() > 0,
			      cursor.takeCaseInsensitive("send") || cursor.takeCaseInsensitive("get"),
			      cursor.atWordEnd
			else { continue }

			cursor.skipWhitespace()
			_ = cursor.take("#")
			/* A placeholder such as `#n`, a number out of range and one that runs
			 into letters all name no pack. */
			guard let pack = cursor.number(maximumDigits: 6), cursor.atWordEnd, packRange.contains(pack) else {
				continue
			}
			return XDCCPackReference(bot: bot, pack: pack, filename: quotedName(in: scalars))
		}
		return nil
	}

	private static func quotedName(in scalars: [Unicode.Scalar]) -> String? {
		let openers: [Unicode.Scalar: Unicode.Scalar] = ["\"": "\"", "\u{201C}": "\u{201D}"]
		guard let open = scalars.firstIndex(where: { openers[$0] != nil }),
		      let closer = openers[scalars[open]],
		      let close = scalars[(open + 1)...].firstIndex(of: closer)
		else { return nil }
		let name = String(String.UnicodeScalarView(scalars[(open + 1) ..< close])).trimmingCharacters(in: .whitespaces)
		return name.isEmpty ? nil : name
	}

	private static func find(_ needle: [Unicode.Scalar], in haystack: [Unicode.Scalar], from start: Int) -> Int? {
		guard needle.isEmpty == false, haystack.count >= needle.count, start <= haystack.count - needle.count else {
			return nil
		}
		return (start ... haystack.count - needle.count).first { offset in
			haystack[offset ..< offset + needle.count].elementsEqual(needle)
		}
	}
}

/// A forward-only reader over a line's scalars, shared by the XDCC parsers.
nonisolated struct XDCCScanner {
	private let scalars: [Unicode.Scalar]
	private(set) var position: Int

	init(_ scalars: [Unicode.Scalar], at position: Int = 0) {
		self.scalars = scalars
		self.position = min(position, scalars.count)
	}

	init(_ text: String) {
		self.init(Array(text.unicodeScalars))
	}

	var isAtEnd: Bool {
		position >= scalars.count
	}

	/// Whether the next scalar, if any, ends a word.
	var atWordEnd: Bool {
		isAtEnd || scalars[position].properties.isAlphabetic == false && scalars[position].isASCIIDigitScalar == false
	}

	var rest: String {
		String(String.UnicodeScalarView(scalars[position...]))
	}

	/// Skips whitespace and says how much there was.
	@discardableResult
	mutating func skipWhitespace() -> Int {
		let start = position
		while isAtEnd == false, scalars[position].properties.isWhitespace {
			position += 1
		}
		return position - start
	}

	mutating func take(_ scalar: Unicode.Scalar) -> Bool {
		guard isAtEnd == false, scalars[position] == scalar else { return false }
		position += 1
		return true
	}

	/// Takes `word` in any ASCII case.
	mutating func takeCaseInsensitive(_ word: String) -> Bool {
		let wanted = Array(word.lowercased().unicodeScalars)
		guard scalars.count - position >= wanted.count else { return false }
		for (offset, scalar) in wanted.enumerated() {
			let candidate = scalars[position + offset]
			guard candidate.isASCII, UInt8(ascii: candidate).lowercasedASCII == UInt8(ascii: scalar) else {
				return false
			}
		}
		position += wanted.count
		return true
	}

	/// A run of ASCII digits no longer than `maximumDigits`. A longer run is
	/// not a number at all, rather than a prefix of one.
	mutating func number(maximumDigits: Int) -> Int? {
		let start = position
		while isAtEnd == false, scalars[position].isASCIIDigitScalar {
			position += 1
		}
		let count = position - start
		guard count > 0, count <= maximumDigits else {
			position = start
			return nil
		}
		return Int(String(String.UnicodeScalarView(scalars[start ..< position])))
	}

	/// The longest run of scalars `belongs` accepts.
	mutating func span(while belongs: (Unicode.Scalar) -> Bool) -> String {
		let start = position
		while isAtEnd == false, belongs(scalars[position]) {
			position += 1
		}
		return String(String.UnicodeScalarView(scalars[start ..< position]))
	}
}

private nonisolated extension Unicode.Scalar {
	var isASCIIDigitScalar: Bool {
		value >= 0x30 && value <= 0x39
	}
}

private nonisolated extension UInt8 {
	var lowercasedASCII: UInt8 {
		self >= 0x41 && self <= 0x5A ? self + 0x20 : self
	}
}
