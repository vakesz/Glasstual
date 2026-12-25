// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The forms of `/ignore` and `/unignore` that edit the address book
 directly, the way its editor does: by mask, by number and with flags.

 A bare nickname with no flags keeps its older meaning — the member's own
 mask, looked up in the conversation — and is left to the caller. */
nonisolated enum IgnoreCommandRequest: Equatable, Sendable {
	case list
	/// Adds or changes the entry for `mask`, turning flags on and off on top
	/// of what a new ignore ignores.
	case ignore(mask: String, flags: [IgnoreFlag: Bool])
	case unignoreMask(String)
	case unignoreNumber(Int)
	case unknownFlag(String)

	init?(command: LocalCommand, arguments: String) {
		let words = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
		guard let first = words.first else { return nil }
		let isMask = first.contains("!") || first.contains("@") || first.contains("*")
		switch command {
		case .ignore:
			if first.lowercased() == "list", words.count == 1 {
				self = .list
				return
			}
			var flags: [IgnoreFlag: Bool] = [:]
			for word in words.dropFirst() {
				guard let sign = word.first, sign == "+" || sign == "-",
				      let flag = IgnoreFlag(rawValue: String(word.dropFirst()).lowercased())
				else {
					self = .unknownFlag(word)
					return
				}
				flags[flag] = sign == "+"
			}
			guard isMask || flags.isEmpty == false else { return nil }
			self = .ignore(mask: isMask ? first : "\(first)!*@*", flags: flags)
		case .unignore:
			guard words.count == 1 else { return nil }
			if let number = Int(first), number > 0 {
				self = .unignoreNumber(number)
			} else if isMask {
				self = .unignoreMask(first)
			} else {
				return nil
			}
		default:
			return nil
		}
	}
}
