// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** A validated IRC nickname, username, and address tuple. */
public nonisolated struct Hostmask: Equatable, Sendable {
	public let nickname: String
	public let username: String
	public let address: String

	public init?(parsing value: String, maximumNicknameLength: Int = 50) {
		// Separators are found on unicode scalars, not Characters, so a "!" or
		// "@" followed by a combining mark still delimits as it did on UTF-16.
		let scalars = value.unicodeScalars

		guard let nicknameSeparator = scalars.firstIndex(of: "!") else {
			return nil
		}

		// An IRC hostmask delimits on the first "@" after the "!". Searching
		// backwards let "nick!user@host@evil" parse as address "evil", which
		// matches a different address book rule than the operator wrote.
		let usernameStart = scalars.index(after: nicknameSeparator)

		guard let addressSeparator = scalars[usernameStart...].firstIndex(of: "@") else {
			return nil
		}

		let nickname = String(scalars[..<nicknameSeparator])
		let username = String(scalars[usernameStart ..< addressSeparator])
		let address = String(scalars[scalars.index(after: addressSeparator)...])

		guard Self.isValidNickname(nickname, maximumLength: maximumNicknameLength),
		      Self.isValidWireUsername(username),
		      Self.isValidAddress(address)
		else {
			return nil
		}

		self.nickname = nickname
		self.username = username
		self.address = address
	}

	public static func isValidNickname(_ value: String, maximumLength: Int = 50) -> Bool {
		// NICKLEN is a byte budget on the wire, so multibyte names count UTF-8.
		guard value != "*", !value.isEmpty, value.utf8.count <= maximumLength else {
			return false
		}
		let source = value as NSString
		return source.containsHostmaskForbiddenCharacters(includingSeparators: true) == false
	}

	/** Whether `value` can be the username half of a hostmask read off the wire.

	 A "!" or "@" inside one would move where the hostmask delimits, so the two
	 readers of the same prefix could disagree about the address an address book
	 rule is matched against. Use ``isValidUsername(_:)`` for a name a person
	 typed: bouncer logins such as `user@client/network` are legitimate there. */
	static func isValidWireUsername(_ value: String) -> Bool {
		let source = value as NSString
		return source.length > 0
			&& source.length <= 40
			&& source.containsHostmaskForbiddenCharacters(includingSeparators: true) == false
	}

	/// Whether `value` is acceptable as a username a person typed into a
	/// configuration field. See ``isValidWireUsername(_:)`` for the wire form.
	static func isValidUsername(_ value: String) -> Bool {
		let source = value as NSString
		return source.length > 0
			&& source.length <= 40
			&& source.containsHostmaskForbiddenCharacters(includingSeparators: false) == false
	}

	static func isValidAddress(_ value: String) -> Bool {
		let source = value as NSString
		return source.length > 0
			&& source.containsHostmaskForbiddenCharacters(includingSeparators: true) == false
	}
}

private nonisolated extension NSString {
	func containsHostmaskForbiddenCharacters(includingSeparators: Bool) -> Bool {
		var forbiddenCharacters: Set<unichar> = [0x00, 0x0A, 0x0D, 0x20]
		if includingSeparators {
			forbiddenCharacters.formUnion([0x21, 0x40])
		}

		return (0 ..< length).contains { forbiddenCharacters.contains(character(at: $0)) }
	}
}
