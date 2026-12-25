// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

extension ServerSession {
	/// The commands that edit a connection's stored configuration.
	func dispatchConfigurationCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		switch command {
		case .transport:
			dispatchTransportCommand(parsed.arguments)
		case .serverconfig:
			printConfigurationLines(
				environment.services.configurationCommands?.performServerConfiguration(parsed.arguments.rest, on: self)
			)
		case .channelconfig:
			printConfigurationLines(environment.services.configurationCommands?.performChannelConfiguration(
				parsed.arguments.rest, on: self, target: targetConversation
			))
		case .ignore, .unignore:
			dispatchIgnoreCommand(command, parsed: parsed, targetConversation: targetConversation)
		default:
			assertHandled(command)
		}
	}

	/// Prints what a configuration command had to say where it was typed.
	private func printConfigurationLines(_ lines: [String]?) {
		for line in lines ?? [] {
			printDebugInformation(line)
		}
	}
}
