// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Masking the credentials a line carries.

 The raw traffic window is a user-visible transcript that ends up pasted into
 bug reports, so every parameter that carries a credential is masked while the
 command and its routing parameters stay legible. Only the lines that name a
 secret are rewritten; everything else is returned untouched.

 Lines are taken apart by Unicode scalar, as ``LineParser`` does: a space
 followed by a combining mark is one `Character` but still ends a parameter. */
public nonisolated enum WireRedaction {
	static let credentialMask = "••••••"

	/** The mechanism names an `AUTHENTICATE` may carry instead of a payload.

	 The first `AUTHENTICATE` of an exchange names the mechanism the session is
	 about to try, and that is the one parameter of the exchange that is not a
	 secret. A log needs it to say which mechanism a login failed under. Only the
	 names this session can send are spared; anything else is a payload. */
	private static let saslMechanismNames = Set(SASLMechanism.allCases.map(\.wireName))

	/// The line, in either direction, as the raw traffic log may show it.
	public static func redactedRawChatLine(_ line: String) -> String {
		let body = line.trimmingCharacters(in: .whitespacesAndNewlines)
		let (prefix, remainder) = splitWirePrefix(body)
		var (parameters, hasTrailing) = wireParameters(remainder)

		guard let command = parameters.first?.uppercased() else {
			return line
		}

		let isRedacted = switch command {
		case "PASS":
			maskPassword(&parameters, hasTrailing: &hasTrailing)
		case "AUTHENTICATE":
			maskAuthentication(&parameters)
		case "OPER":
			maskParameters(&parameters, in: 2 ..< 3)
		case "IDENTIFY":
			maskParameters(&parameters, in: 1 ..< parameters.count)
		case "REGISTER", "VERIFY":
			maskAccountRegistration(&parameters, hasTrailing: &hasTrailing)
		case "BOUNCER":
			maskBouncerAttributes(&parameters)
		case "JOIN":
			maskJoinKeys(&parameters)
		case "MODE":
			maskChannelKeys(inModeParameters: &parameters, startingAt: 2)
		case "324":
			// RPL_CHANNELMODEIS names the reader before the channel.
			maskChannelKeys(inModeParameters: &parameters, startingAt: 3)
		case "PRIVMSG", "NOTICE", "SQUERY":
			maskMessage(&parameters, textAt: 2)
		case "CPRIVMSG", "CNOTICE":
			// These name a shared channel between the receiver and the text.
			maskMessage(&parameters, textAt: 3)
		default:
			maskServiceCommand(&parameters)
		}

		guard isRedacted else {
			return line
		}

		let lastIndex = parameters.count - 1

		return prefix + parameters.enumerated().map { index, value in
			index == lastIndex && hasTrailing ? ":\(value)" : value
		}.joined(separator: " ")
	}

	// MARK: - Commands

	/* Each of these masks what one command carries and reports whether anything
	 was, so that a line with no secret goes back exactly as it came. */

	private static func maskParameters(_ parameters: inout [String], in range: Range<Int>) -> Bool {
		let present = range.clamped(to: 0 ..< parameters.count)

		for index in present {
			parameters[index] = credentialMask
		}

		return present.isEmpty == false
	}

	/// A bouncer password can be several parameters wide, so none survive.
	private static func maskPassword(_ parameters: inout [String], hasTrailing: inout Bool) -> Bool {
		guard parameters.count >= 2 else { return false }

		parameters = [parameters[0], credentialMask]
		hasTrailing = false

		return true
	}

	/// "+" is the empty response and "*" aborts: neither is a secret, and
	/// neither is the mechanism name that opens the exchange.
	private static func maskAuthentication(_ parameters: inout [String]) -> Bool {
		guard parameters.count >= 2,
		      ["+", "*"].contains(parameters[1]) == false,
		      saslMechanismNames.contains(parameters[1].uppercased()) == false
		else { return false }

		parameters[1] = credentialMask

		return true
	}

	/// The second parameter is the comma list of channel keys, one per channel
	/// in the order of the first. Empty slots stay empty.
	private static func maskJoinKeys(_ parameters: inout [String]) -> Bool {
		guard parameters.count >= 3 else { return false }

		parameters[2] = pieces(of: parameters[2], separatedBy: ",").map { key in
			key.isEmpty ? key : credentialMask
		}.joined(separator: ",")

		return true
	}

	/// `BOUNCER ADDNETWORK` and `CHANGENETWORK` carry the upstream password as
	/// the `pass` attribute of a list. The other attributes stay legible.
	private static func maskBouncerAttributes(_ parameters: inout [String]) -> Bool {
		var isRedacted = false

		for index in parameters.indices.dropFirst(2) {
			parameters[index] = pieces(of: parameters[index], separatedBy: ";").map { attribute in
				let parts = pieces(of: attribute, separatedBy: "=")

				guard parts.count > 1, parts[0].lowercased() == "pass" else {
					return attribute
				}

				isRedacted = true

				return "\(parts[0])=\(credentialMask)"
			}.joined(separator: ";")
		}

		return isRedacted
	}

	private static func maskMessage(_ parameters: inout [String], textAt index: Int) -> Bool {
		guard parameters.count > index else { return false }

		let redacted = redactedServiceMessage(parameters[index], sentTo: parameters[1])
		guard redacted != parameters[index] else { return false }

		parameters[index] = redacted

		return true
	}

	/** Masks a message sent with a service's own command, such as `NICKSERV` or
	 `CS`. Any other command carries nothing this knows to be secret.

	 The verb and its secret arrive either as separate parameters or as one
	 trailing parameter, and the redaction answers with the same tokens in the
	 same order. Putting them back into the parameters they came from keeps the
	 logged line the shape that went out. */
	private static func maskServiceCommand(_ parameters: inout [String]) -> Bool {
		guard parameters.count >= 2, let service = serviceName(forCommand: parameters[0]) else { return false }

		let message = parameters.dropFirst().joined(separator: " ")
		let redacted = redactedServiceMessage(message, sentTo: service)
		guard redacted != message else { return false }

		parameters = [parameters[0]] + regrouped(redacted, like: Array(parameters.dropFirst()))

		return true
	}

	/** Masks what `REGISTER` and `VERIFY` carry.

	 `REGISTER <account> <email> <password>` keeps the account legible; the
	 email address is personal data and the password a secret.
	 `VERIFY <account> <code>` loses the code, which proves the address. A
	 trailing parameter with spaces is one parameter here. */
	private static func maskAccountRegistration(_ parameters: inout [String], hasTrailing: inout Bool) -> Bool {
		let isRegister = parameters[0].uppercased() == "REGISTER"
		let secretIndex = isRegister ? 3 : 2

		guard parameters.count > secretIndex else { return false }

		if isRegister, parameters[2] != "*" {
			parameters[2] = credentialMask
		}
		parameters[secretIndex] = credentialMask
		hasTrailing = hasTrailing && parameters.count > secretIndex + 1

		return true
	}

	// MARK: - Channel keys

	/// Mode letters that take an argument whether they are set or unset.
	private static let modesWithArgument: Set<Character> = ["k", "b", "e", "I", "o", "v", "h", "q", "a"]
	/// Mode letters that take an argument only when they are set.
	private static let modesWithSetArgument: Set<Character> = ["l"]
	/// Mode letters known to take no argument. A letter in neither set is
	/// unknown, and an unknown letter may or may not consume an argument.
	private static let modesWithoutArgument: Set<Character> = [
		"i", "m", "n", "p", "s", "t", "r", "c", "C", "S", "R", "M", "N", "T", "z", "u", "Q", "K",
	]

	/** Masks the argument of every `k` in the mode changes that start at `start`.

	 A line may hold several mode strings: `-o nick +k key`. The first parameter
	 is always one, and a later one is when it starts with a sign and no letter
	 before it is still owed an argument. Each is walked with its `+`/`-` state so
	 that a letter picks up the argument that belongs to it: `+lk 10 key` and
	 `+kl key 10` both mask only the key.

	 A letter this walk does not know may consume an argument or not, so the
	 alignment cannot be trusted past it. When the line sets or removes a key as
	 well, everything behind that letter's mode string is masked, which loses
	 legibility rather than a key. */
	private static func maskChannelKeys(inModeParameters parameters: inout [String], startingAt start: Int) -> Bool {
		var owedArgumentsAreKeys: [Bool] = []
		var isRedacted = false
		var namesKey = false
		var firstUnaligned: (parameter: Int, word: Int)?

		for index in parameters.indices.dropFirst(start) {
			guard owedArgumentsAreKeys.isEmpty else {
				if owedArgumentsAreKeys.removeFirst() {
					parameters[index] = credentialMask
					isRedacted = true
				}
				continue
			}

			let walk = walkModeWords(of: parameters[index], isFirst: index == start)

			parameters[index] = walk.redacted
			owedArgumentsAreKeys = walk.owedArgumentsAreKeys
			isRedacted = isRedacted || walk.isRedacted
			namesKey = namesKey || walk.namesKey

			if firstUnaligned == nil, let word = walk.firstUnalignedWord {
				firstUnaligned = (index, word)
			}
		}

		guard namesKey, let firstUnaligned else {
			return isRedacted
		}

		let words = pieces(of: parameters[firstUnaligned.parameter], separatedBy: " ")

		parameters[firstUnaligned.parameter] = masking(words, after: firstUnaligned.word)
		let masksLaterParameters = maskParameters(
			&parameters, in: firstUnaligned.parameter + 1 ..< max(firstUnaligned.parameter + 1, parameters.count)
		)

		return isRedacted || masksLaterParameters || words.count > firstUnaligned.word
	}

	/// What reading one parameter as mode strings found.
	private struct ModeWordWalk {
		var redacted = ""
		/// The arguments still owed when the parameter ends, and whether each is
		/// a channel key.
		var owedArgumentsAreKeys: [Bool] = []
		var isRedacted = false
		var namesKey = false
		/// The first word behind a mode string with an unknown letter.
		var firstUnalignedWord: Int?
	}

	/** Walks a parameter that starts where a mode string may.

	 It is read by word, because a mode string and its arguments may share one
	 trailing parameter: `:+k key`. A word behind a key that no letter is owed may
	 be the rest of that key, and is masked with it. */
	private static func walkModeWords(of parameter: String, isFirst: Bool) -> ModeWordWalk {
		var walk = ModeWordWalk()
		var words = pieces(of: parameter, separatedBy: " ")
		var expectsModeString = isFirst

		for index in words.indices where words[index].isEmpty == false {
			let word = words[index]
			var isSecret = false

			if walk.owedArgumentsAreKeys.isEmpty == false {
				isSecret = walk.owedArgumentsAreKeys.removeFirst()
			} else if expectsModeString || word.hasPrefix("+") || word.hasPrefix("-") {
				let change = keyArguments(ofModeString: word)

				walk.owedArgumentsAreKeys = change.argumentsAreKeys
				walk.namesKey = walk.namesKey || change.argumentsAreKeys.contains(true)

				if change.hasUnknownLetter, walk.firstUnalignedWord == nil {
					walk.firstUnalignedWord = index + 1
				}
			} else {
				isSecret = walk.isRedacted
			}

			if isSecret {
				words[index] = credentialMask
				walk.isRedacted = true
			}
			expectsModeString = false
		}

		walk.redacted = words.joined(separator: " ")

		return walk
	}

	/// The arguments one mode string takes, in order, and whether each is a
	/// channel key.
	private static func keyArguments(ofModeString modeString: String) -> (argumentsAreKeys: [Bool], hasUnknownLetter: Bool) {
		var argumentsAreKeys: [Bool] = []
		var hasUnknownLetter = false
		var isSetting = true

		for letter in modeString {
			if letter == "+" || letter == "-" {
				isSetting = letter == "+"
			} else if modesWithArgument.contains(letter) || (isSetting && modesWithSetArgument.contains(letter)) {
				argumentsAreKeys.append(letter == "k")
			} else if modesWithSetArgument.contains(letter) == false, modesWithoutArgument.contains(letter) == false {
				hasUnknownLetter = true
			}
		}

		return (argumentsAreKeys, hasUnknownLetter)
	}

	// MARK: - Taking a line apart

	/** `redacted` cut back into parameters as wide as the ones it came from.

	 The redaction works on the parameters joined into one string, and each
	 parameter may itself be several tokens wide — a trailing parameter is the
	 rest of the line. Token counts are preserved by the redaction, so the widths
	 are enough to put the pieces back; a mismatch means something replaced more
	 than it masked, and the tokens go back one per parameter with the remainder
	 on the last. */
	private static func regrouped(_ redacted: String, like original: [String]) -> [String] {
		var tokens = pieces(of: redacted, separatedBy: " ")
		var result: [String] = []

		for parameter in original {
			let width = pieces(of: parameter, separatedBy: " ").count

			guard tokens.count >= width, result.count < original.count - 1 else {
				break
			}

			result.append(tokens.prefix(width).joined(separator: " "))
			tokens.removeFirst(width)
		}

		result.append(tokens.joined(separator: " "))

		return result
	}

	/// `text` cut at every `separator`, empty pieces included, so that joining
	/// the pieces gives `text` back.
	public static func pieces(of text: String, separatedBy separator: Unicode.Scalar) -> [String] {
		text.unicodeScalars.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
	}

	/// The message tags and source prefix, which name no secret and are kept
	/// whole, split from the command and its parameters.
	private static func splitWirePrefix(_ line: String) -> (prefix: String, remainder: Substring.UnicodeScalarView) {
		var prefix = ""
		var remainder = line.unicodeScalars[...]

		while let marker = remainder.first, marker == "@" || marker == ":" {
			guard let space = remainder.firstIndex(of: " ") else {
				return (prefix, remainder)
			}

			let boundary = remainder.index(after: space)
			prefix += String(remainder[..<boundary])
			remainder = remainder[boundary...]
		}

		return (prefix, remainder)
	}

	/// The command and its parameters, with the trailing parameter's `:`
	/// removed and reported separately so it can be put back.
	private static func wireParameters(
		_ body: Substring.UnicodeScalarView
	) -> (parameters: [String], hasTrailing: Bool) {
		var parameters: [String] = []
		var remainder = body

		while remainder.isEmpty == false {
			if remainder.first == ":" {
				parameters.append(String(remainder.dropFirst()))

				return (parameters, true)
			}

			let parameter = remainder.prefix { $0 != " " }

			parameters.append(String(parameter))
			remainder = remainder[parameter.endIndex...].drop { $0 == " " }
		}

		return (parameters, false)
	}
}
