// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The longest nickname to read out of a hostmask. RFC 2812 fixes no ceiling
/// and servers differ, so this is the widest any network is known to allow.
public nonisolated let defaultHostmaskNicknameLength = 50

/** The string-level questions the protocol layer asks about a name.

 Every one of these reads a name the server sent or the user typed and says
 what kind of name it is, or takes it apart. These queries use the grammar
 alone; the ones a session's ISUPPORT answers are in
 Chat/Session/ServerSession+Properties. */
public nonisolated extension String { // nonisolated: pure
	var isValidInternetAddress: Bool {
		guard isEmpty == false else {
			return false
		}

		if isIPAddress || self == "localhost" {
			return true
		}

		return onlyContainsCharacters(from: .hostNameCharacters)
	}

	var isValidInternetPort: Bool {
		guard let value = Int(self) else {
			return false
		}

		return value.isValidInternetPort
	}

	/// The receiver parsed as `nickname!username@address`, or `nil` when it is
	/// not a hostmask. Nickname length is bounded by the protocol default.
	private var hostmask: Hostmask? {
		Hostmask(parsing: self, maximumNicknameLength: defaultHostmaskNicknameLength)
	}

	var isHostmask: Bool {
		hostmask != nil
	}

	/// Whether the receiver could be the address half of a hostmask. RFC 2812
	/// 2.3.1 fixes what that may contain and no ISUPPORT token widens it, so
	/// there is nothing for the connection to say.
	var isHostmaskAddress: Bool {
		Hostmask.isValidAddress(self)
	}

	/// Whether the receiver could be the username half of a hostmask. Fixed by
	/// the grammar, like the address.
	var isHostmaskUsername: Bool {
		Hostmask.isValidUsername(self)
	}

	var isHostmaskNickname: Bool {
		Hostmask.isValidNickname(self, maximumLength: defaultHostmaskNicknameLength)
	}

	/** Whether the name starts with any prefix an IRC network is known to use.

	 This is the syntactic question, for the call sites that have no connection
	 to ask — validating a name the user typed, or one read out of a URL. Once
	 there is a session, `isChannelName(on:)` asks the narrower one the server
	 actually answered with ISUPPORT `CHANTYPES`. */
	var isChannelName: Bool {
		guard let firstCharacter = utf16.first else {
			return false
		}

		return firstCharacter == 0x23 || firstCharacter == 0x26 || firstCharacter == 0x2B
			|| firstCharacter == 0x21 || firstCharacter == 0x7E || firstCharacter == 0x3F
	}

	/// The nickname half of a hostmask, or the whole string when it is not one.
	var nicknameFromHostmask: String {
		hostmask?.nickname ?? self
	}

	/** Another nickname to try once this one is taken: the receiver with a pad
	 character added, or, when there is no room for one, with its last character
	 that is not padding replaced. `nil` when only padding is left.

	 Lengths are UTF-8 bytes, as `NICKLEN` is, and a cut never splits a
	 character. */
	func padNickname(withCharacter padCharacter: unichar, maximumLength: UInt) -> String? {
		precondition(padCharacter != 0)
		precondition(maximumLength > 0)

		let padding = String(utf16CodeUnits: [padCharacter], count: 1)
		let fitted = truncated(toUTF8Bytes: Int(min(maximumLength, UInt(utf8.count))))

		if UInt(fitted.utf8.count + padding.utf8.count) <= maximumLength {
			return fitted + padding
		}

		var characters = Array(fitted)
		guard let last = characters.lastIndex(where: { String($0) != padding }) else {
			return nil
		}

		characters[last] = Character(padding)

		return String(characters)
	}

	var isModeSymbol: Bool {
		guard utf16.count == 1, let scalar = unicodeScalars.first else {
			return false
		}

		return CharacterSet.asciiLetters.contains(scalar)
	}
}
