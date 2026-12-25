// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// One element of a compiled hostmask glob.
nonisolated enum HostmaskGlobToken: Equatable, Sendable {
	case literal(Unicode.Scalar)
	/// `?`
	case anyCharacter
	/// `*`
	case anySequence
}

/// Compiles and runs hostmask globs.
///
/// Translating a glob into a regular expression (`*` becomes `.*?`) is
/// exponentially backtrackable: six wildcards against a 70 character
/// hostmask took seconds, nine took minutes, on the main thread, against a
/// server-controlled subject. This matcher is linear in the worst case.
nonisolated enum HostmaskGlob {
	/// `\` escapes the character that follows it, so a mask can contain a
	/// literal `*` or `?`; anywhere else it is an ordinary character.
	static func compile(_ hostmask: String) -> [HostmaskGlobToken] {
		var tokens: [HostmaskGlobToken] = []
		var scalars = Substring(hostmask).unicodeScalars[...]

		while let scalar = scalars.first {
			scalars = scalars.dropFirst()

			switch scalar {
			case "*":
				// Adjacent wildcards add nothing but backtracking.
				if tokens.last != .anySequence {
					tokens.append(.anySequence)
				}
			case "?":
				tokens.append(.anyCharacter)
			case "\\":
				guard let escaped = scalars.first else {
					tokens.append(.literal(scalar))
					continue
				}

				scalars = scalars.dropFirst()
				tokens.append(.literal(escaped))
			default:
				tokens.append(.literal(scalar))
			}
		}

		return tokens
	}

	/// The compiled mask with every literal folded.
	///
	/// A nickname is a byte string with its own case rules: RFC 1459 §2.2
	/// makes `[`, `]`, `\` and `~` the upper-case forms of `{`, `}`, `|` and
	/// `^`, so an ignore on `nick[home]` has to match `nick{home}`. Swift's
	/// `lowercased()` knows neither that nor where to stop, and `IRCCaseFolding`
	/// does.
	///
	/// Folding the mask *before* compiling would eat its syntax: `\` is both
	/// the escape character and the upper-case form of `|`, so `a\*b` would
	/// fold to `a|*b` and stop meaning "a literal asterisk".
	static func compile(_ hostmask: String, caseMapping: ISupportCaseMapping) -> [HostmaskGlobToken] {
		var result: [HostmaskGlobToken] = []
		var literal = ""
		for token in compile(hostmask) {
			if case let .literal(scalar) = token {
				literal.unicodeScalars.append(scalar)
			} else {
				result.append(contentsOf: IRCCaseFolding.fold(literal, using: caseMapping).unicodeScalars.map(HostmaskGlobToken.literal))
				literal = ""
				result.append(token)
			}
		}
		result.append(contentsOf: IRCCaseFolding.fold(literal, using: caseMapping).unicodeScalars.map(HostmaskGlobToken.literal))
		return result
	}

	/// `tokens` must already be folded by `IRCCaseFolding.fold(_:using:)` under the
	/// same mapping; the subject is folded here.
	static func matches(
		tokens: [HostmaskGlobToken],
		subject: String,
		caseMapping: ISupportCaseMapping
	) -> Bool {
		let subject = Array(IRCCaseFolding.fold(subject, using: caseMapping).unicodeScalars)

		var tokenIndex = 0
		var subjectIndex = 0
		var wildcardTokenIndex: Int?
		var wildcardSubjectIndex = 0

		while subjectIndex < subject.count {
			if tokenIndex < tokens.count {
				switch tokens[tokenIndex] {
				case .anySequence:
					wildcardTokenIndex = tokenIndex
					wildcardSubjectIndex = subjectIndex
					tokenIndex += 1
					continue
				case .anyCharacter:
					tokenIndex += 1
					subjectIndex += 1
					continue
				case let .literal(scalar) where scalar == subject[subjectIndex]:
					tokenIndex += 1
					subjectIndex += 1
					continue
				case .literal:
					break
				}
			}

			// Give the most recent `*` one more character and try again.
			guard let wildcardTokenIndex else {
				return false
			}

			tokenIndex = wildcardTokenIndex + 1
			wildcardSubjectIndex += 1
			subjectIndex = wildcardSubjectIndex
		}

		while tokenIndex < tokens.count, tokens[tokenIndex] == .anySequence {
			tokenIndex += 1
		}

		return tokenIndex == tokens.count
	}
}
