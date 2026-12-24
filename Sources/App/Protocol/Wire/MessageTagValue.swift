// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The escaping IRCv3 message-tags gives a tag's value.

 A `;`, a space, a backslash, CR and LF would end the tag or the line, so each
 travels as a backslash and a letter. soju's bouncer attributes use the same
 escapes. Both directions work on Unicode scalars: a delimiter followed by a
 combining mark is one `Character`, but on the wire it is still a delimiter. */
nonisolated enum MessageTagValue {
	static func escaped(_ value: String) -> String {
		var result = String.UnicodeScalarView()

		for scalar in value.unicodeScalars {
			switch scalar {
			case "\\": result.append(contentsOf: "\\\\".unicodeScalars)
			case ";": result.append(contentsOf: "\\:".unicodeScalars)
			case " ": result.append(contentsOf: "\\s".unicodeScalars)
			case "\r": result.append(contentsOf: "\\r".unicodeScalars)
			case "\n": result.append(contentsOf: "\\n".unicodeScalars)
			default: result.append(scalar)
			}
		}

		return String(result)
	}

	/// An escape the specification does not define stands for the character
	/// after the backslash, and a backslash that ends the value is dropped.
	static func unescaped(_ value: Substring.UnicodeScalarView) -> String {
		var result = String.UnicodeScalarView()
		var remainder = value

		while let scalar = remainder.popFirst() {
			guard scalar == "\\" else {
				result.append(scalar)
				continue
			}

			switch remainder.popFirst() {
			case ":": result.append(";")
			case "s": result.append(" ")
			case "r": result.append("\r")
			case "n": result.append("\n")
			case let other?: result.append(other)
			case nil: break
			}
		}

		return String(result)
	}
}
