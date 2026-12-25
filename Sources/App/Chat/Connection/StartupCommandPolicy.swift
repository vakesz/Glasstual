// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// Uses the same command parser as interactive input. Only identification
/// commands count; words inside a message or an unrelated raw command do not.
enum StartupCommandPolicy {
	static func identifiesNickServ(_ input: String) -> Bool {
		guard let parsed = ParsedUserCommand(input) else { return false }
		switch parsed.localCommand {
		case .raw, .quote, .araw, .aquote:
			return identifiesNickServOnWire(parsed.arguments.rest)
		case .msg, .smsg, .umsg:
			var arguments = parsed.arguments
			let target = arguments.next()
			return identifiesNickServOnWire("PRIVMSG \(target) :\(arguments.rest)")
		default:
			return identifiesNickServOnWire(input)
		}
	}

	static func identifiesNickServOnWire(_ line: String) -> Bool {
		guard let message = Message(line: line) else { return false }
		let body: String
		switch message.command {
		case "PRIVMSG":
			guard message.params.count == 2,
			      message.params[0].components(separatedBy: "@").first?.lowercased() == "nickserv"
			else { return false }
			body = message.params[1]
		case "NICKSERV", "NS":
			body = message.params.joined(separator: " ")
		default: return false
		}
		var tokens = CommandTokenizer(body)
		return tokens.nextToken().caseInsensitiveCompare("IDENTIFY") == .orderedSame && !tokens.nextToken().isEmpty
	}
}
