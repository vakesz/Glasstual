// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	func dispatchRawCommand(_ command: LocalCommand, parsed: ParsedUserCommand) {
		let arguments = parsed.arguments.rest

		switch command {
		case .aquote, .araw:
			guard isConnected, requireArguments(parsed.arguments, for: parsed.command) else { return }
			for session in allSessions {
				session.sendLine(arguments)
			}

		case .quote, .raw:
			guard isConnected, requireArguments(parsed.arguments, for: parsed.command) else { return }
			sendLine(arguments)

		case .cap, .caps:
			let capabilities = enabledCapabilitiesStringValue
			printDebugInformation(
				capabilities.isEmpty
					? String(localized: .IRC.thereAreNoCapabilities)
					: String(localized: .IRC.followingCapabilitiesAreCurrentlyEnabled(capabilities))
			)

		case .debug, .echo:
			guard requireArguments(parsed.arguments, for: parsed.command) else { return }
			if arguments.caseInsensitiveCompare("raw on") == .orderedSame {
				createRawDataLogConsole()
			} else if arguments.caseInsensitiveCompare("raw off") == .orderedSame {
				destroyRawDataLogConsole()
			} else {
				printDebugInformation(arguments)
			}

		default:
			assertHandled(command)
		}
	}
}
