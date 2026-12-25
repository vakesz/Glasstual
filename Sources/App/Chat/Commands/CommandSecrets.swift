// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// When a line of a command holds a password, a token or a code.
enum SecretRule: Sendable, Equatable {
	case never
	case always
	/// The first argument is one of these words.
	case subcommand(Set<String>)
	/// The argument at one of these positions names a setting that is a secret.
	case setting(Set<String>, position: ClosedRange<Int>)
	/// `/server` with a password behind the address.
	case serverPassword
	/// The arguments are an IRC line, which ``WireRedaction`` would mask.
	case wireLine
	/// The arguments are a target and a message, which ``WireRedaction`` would
	/// mask because the target is a service.
	case serviceMessage
	/// The arguments end in another command: `/timer 5 /msg NickServ …`.
	case nestedCommand
}

/** The `/serverconfig` and `/channelconfig` settings that hold a secret.

 Such a setting is asked for in a secure field; a line that names one is kept
 out of input history in case the secret was typed after it anyway. */
nonisolated enum ConfigurationSecrets {
	/// `connect-commands` is here because a connect command often carries a
	/// services password; a line that edits them stays out of input history.
	static let serverFields: Set<String> = [
		"server-password", "nickname-password", "proxy-password", "sasl-token", "connect-commands",
	]
	static let channelFields: Set<String> = ["key"]
}

extension LocalCommand {
	/** Whether text typed into the message field holds a secret, and so must stay
	 out of input history and every draft the history keeps.

	 Every line is checked. Text that is not a command, and `//text`, which is
	 sent as a message, holds none. */
	static func inputCarriesSecret(_ text: String) -> Bool {
		text.split(whereSeparator: \.isNewline).contains { line in
			let trimmed = line.drop { $0.isWhitespace }

			guard trimmed.hasPrefix("/"), trimmed.hasPrefix("//") == false else { return false }

			return commandCarriesSecret(String(trimmed.dropFirst()))
		}
	}

	/// `line` is a command without its slash.
	private static func commandCarriesSecret(_ line: String) -> Bool {
		var arguments = CommandArguments(line)
		let name = arguments.next()

		/* A name that is not a command goes to the server as it was typed, so
		 `/oper` and `/ns` are read as the wire line they become. */
		guard let command = LocalCommand(typedName: name) else {
			return wireLineCarriesSecret("\(name) \(arguments.rest)")
		}

		return command.descriptor.secret.matches(arguments)
	}

	fileprivate static func wireLineCarriesSecret(_ line: String) -> Bool {
		var arguments = CommandArguments(line)

		return credentialCommands.contains(arguments.next().uppercased())
			|| WireRedaction.redactedRawChatLine(line) != line
	}

	fileprivate static func nestedLineCarriesSecret(_ line: String) -> Bool {
		commandCarriesSecret(line.hasPrefix("/") ? String(line.dropFirst()) : line)
	}

	/// The wire commands that exist to carry a credential. One of them counts
	/// even when it is too short to hold what ``WireRedaction`` masks.
	private static let credentialCommands: Set<String> = ["PASS", "OPER", "AUTHENTICATE", "REGISTER", "VERIFY"]
}

private extension SecretRule {
	func matches(_ arguments: CommandArguments) -> Bool {
		var arguments = arguments

		switch self {
		case .never:
			return false
		case .always:
			return true
		case let .subcommand(words):
			return words.contains(arguments.next().lowercased())
		case let .setting(names, positions):
			let words = (0 ... positions.upperBound).map { _ in arguments.next().lowercased() }
			return words[positions].contains(where: names.contains)
		case .serverPassword:
			return Self.serverLineHasPassword(arguments)
		case .wireLine:
			return LocalCommand.wireLineCarriesSecret(arguments.rest)
		case .serviceMessage:
			let targets = WireRedaction.pieces(of: arguments.next(), separatedBy: ",")
			let message = arguments.rest
			return targets.contains { WireRedaction.redactedServiceMessage(message, sentTo: $0) != message }
		case .nestedCommand:
			_ = arguments.next()
			var afterRepeat = arguments
			if Int(afterRepeat.next()) != nil {
				arguments = afterRepeat
			}
			return LocalCommand.nestedLineCarriesSecret(arguments.rest)
		}
	}

	/// An address that does not parse says nothing about what follows it, so a
	/// line long enough to hold a password counts as having one.
	private static func serverLineHasPassword(_ arguments: CommandArguments) -> Bool {
		let request = ServerConnectionRequest.parse(
			arguments.rest,
			channels: nil,
			options: ServerConnectionOptions(
				connectWhenCreated: false,
				mergeConnectionIfPossible: false,
				selectFirstChannelAdded: false
			)
		)

		return request.map { $0.serverPassword != nil } ?? (arguments.tokenCount >= 3)
	}
}
