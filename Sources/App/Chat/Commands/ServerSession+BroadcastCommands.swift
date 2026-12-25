// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchBroadcastCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command) else { return }
		let remoteCommand: RemoteCommand = command == .amsg ? .privmsg : .privmsgAction
		for session in broadcastTargets(whenAllConnections: environment.settings.amsgAllConnections) {
			let channels = session.conversationList.filter { $0.isActive && $0.isChannel }
			session.sendText(parsed.arguments.attributedRest, as: remoteCommand, toConversations: channels)
		}
	}

	/// `/ctcp <nickname> <command>`: the target is always the one typed.
	func dispatchCTCPCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		guard isLoggedIn else { return }
		var arguments = parsed.arguments
		let targetName = arguments.next()
		let subcommand = arguments.next().uppercased()
		guard requireArguments(subcommand, for: parsed.command) else { return }
		if command == .ctcpreply {
			sendCTCPReply(targetName, command: subcommand, text: arguments.rest)
		} else if CTCPVerb(wireName: subcommand) == .ping {
			sendCTCPPing(targetName)
		} else {
			sendCTCPQuery(targetName, command: subcommand, text: arguments.rest)
		}
	}
}
