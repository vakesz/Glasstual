// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchNativeOperatorCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		var arguments = parsed.arguments
		switch command {
		case .gline, .gzline, .shun, .zline:
			guard isLoggedIn, let wireCommand = command.relayedRemoteCommand else { return }
			let firstSegment = arguments.next()
			let secondSegment = arguments.next()
			/* An absent reason is no parameter at all. Passed through as an empty
			 string it became a bare trailing colon — `GLINE nick 30d :` — which
			 several ircds read as a reason of one space. */
			send(
				wireCommand,
				arguments: [firstSegment, secondSegment, arguments.rest].filter { $0.isEmpty == false }
			)

		case .tempshun:
			guard isLoggedIn else { return }
			let mask = arguments.next()
			send(.tempshun, arguments: [mask, arguments.rest].filter { $0.isEmpty == false })

		case .kill:
			guard isLoggedIn else { return }
			let nickname = arguments.next()
			guard requireArguments(nickname, for: parsed.command) else { return }
			let reason = arguments.isEmpty
				? environment.settings.irCopDefaultKillMessage
				: arguments.rest
			send(.kill, arguments: [nickname, reason])

		default:
			assertHandled(command)
		}
	}

	/// `/globops` and its kind: the whole line is one message.
	func dispatchOperatorMessage(_ command: LocalCommand, parsed: ParsedUserCommand) {
		guard isLoggedIn, requireArguments(parsed.arguments, for: parsed.command),
		      let wireCommand = command.relayedRemoteCommand
		else { return }
		send(wireCommand, arguments: [parsed.arguments.rest])
	}
}
