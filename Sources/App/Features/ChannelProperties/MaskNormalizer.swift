// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** How the server spells an extended ban, as `EXTBAN` and `ACCOUNTEXTBAN`
 announced it. */
nonisolated struct ExtendedBanSyntax: Equatable, Sendable {
	/// What every extended ban starts with. `nil` or empty on a server whose
	/// extended bans carry no prefix.
	var prefix: String?
	/// The letters `EXTBAN` lists.
	var types: [String] = []
	/// The names `ACCOUNTEXTBAN` lists.
	var accountNames: [String] = []

	/** Whether `text` is an extended ban, which is sent as it was typed.

	 A server that announced no syntax is given the benefit of the doubt for the
	 two common spellings, `$a:account` and `~a:account`. */
	func isExtendedBan(_ text: String) -> Bool {
		guard isAdvertised else {
			return Self.looksLikeExtendedBan(text)
		}
		guard let prefix, prefix.isEmpty == false else {
			let ban = Self.parts(of: text)
			return isAdvertised(ban.name) && ban.argument?.isEmpty == false && ban.argument?.hasPrefix(":") == false
		}
		guard text.hasPrefix(prefix) else { return false }
		let ban = Self.parts(of: String(text.dropFirst(prefix.count)))
		return isAdvertised(ban.name) || (ban.argument != nil && Self.isName(ban.name))
	}

	private var isAdvertised: Bool {
		prefix?.isEmpty == false || types.isEmpty == false || accountNames.isEmpty == false
	}

	private func isAdvertised(_ name: String) -> Bool {
		types.contains(name) || accountNames.contains(name)
	}

	private static func looksLikeExtendedBan(_ text: String) -> Bool {
		guard let sigil = text.first, sigil == "$" || sigil == "~" else { return false }
		let ban = parts(of: String(text.dropFirst()))
		return isName(ban.name) && (sigil == "$" || ban.argument != nil)
	}

	/// The ban's name and what follows its colon. A leading `~` negates the ban
	/// and belongs to neither.
	private static func parts(of body: String) -> (name: String, argument: String?) {
		let positive = body.hasPrefix("~") ? body.dropFirst() : Substring(body)
		guard let colon = positive.firstIndex(of: ":") else { return (String(positive), nil) }
		return (String(positive[..<colon]), String(positive[positive.index(after: colon)...]))
	}

	/// A hostmask has a `!` or an `@` before any colon; a ban's name has neither.
	private static func isName(_ text: String) -> Bool {
		text.isEmpty == false && text.contains("!") == false && text.contains("@") == false
	}
}

extension ISupport {
	var extendedBanSyntax: ExtendedBanSyntax {
		ExtendedBanSyntax(
			prefix: table.extendedBanPrefix,
			types: table.extendedBanTypes,
			accountNames: table.accountExtendedBanNames
		)
	}
}

/** Turns what the user typed into the mask an access list is asked to hold.

 A pure function of the text and the server's extended-ban syntax: nothing here
 touches a session, so what a bare nickname, a host or an extended ban becomes
 can be asserted without a server. The server remains the authority on whether a
 mask is acceptable; this only rules out what could never reach it as one
 parameter. */
enum MaskNormalizer {
	/// Why a mask cannot be sent.
	enum Rejection: Error, Equatable, Sendable {
		case empty
		case containsWhitespace
		/// A leading colon would turn the mask into the trailing parameter.
		case startsWithColon
		case tooLong
	}

	/// The longest mask accepted. Servers cap a mask well below a line; this keeps
	/// a pasted paragraph from being sent at all.
	static let maximumLength = 200

	static func normalize(_ input: String, extendedBans: ExtendedBanSyntax) -> Result<String, Rejection> {
		let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard text.isEmpty == false else { return .failure(.empty) }
		guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
			return .failure(.containsWhitespace)
		}
		/* An address such as `::1` starts with a colon too, but it becomes the
		 host of a mask and no longer leads the parameter. */
		if isAddress(text) {
			return .success("*!*@\(text)")
		}
		guard text.hasPrefix(":") == false else { return .failure(.startsWithColon) }
		guard text.utf8.count <= maximumLength else { return .failure(.tooLong) }

		return .success(extendedBans.isExtendedBan(text) ? text : hostmask(text))
	}

	/// An IPv4 or IPv6 address, or a range of them written with a prefix length.
	private static func isAddress(_ text: String) -> Bool {
		let parts = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
		guard let address = parts.first, String(address).isIPAddress else { return false }
		return parts.count == 1 || UInt8(parts[1]) != nil
	}

	/// The `nick!user@host` form of `text`, or `text` itself when it already is one.
	private static func hostmask(_ text: String) -> String {
		switch (text.contains("!"), text.contains("@")) {
		case (true, true):
			text
		case (false, true):
			"*!\(text)"
		case (true, false):
			"\(text)@*"
		case (false, false):
			/* A nickname cannot hold a dot, a colon or a slash, so any of them
			 makes this a host, an address or a cloak rather than a nick. */
			text.contains { ".:/".contains($0) } ? "*!*@\(text)" : "\(text)!*@*"
		}
	}
}
