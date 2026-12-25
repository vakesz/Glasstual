// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

private struct ChannelModerationInvocation {
	let command: LocalCommand
	let channelName: String
	let channel: Conversation?
	let nickname: String
	let remainingArguments: String

	/// The moderation commands that set or clear a list mode before, or
	/// instead of, kicking.
	static let modeCommands: Set<LocalCommand> = [.ban, .banaccount, .kb, .kickban, .quiet, .unban, .unquiet]

	static let kickCommands: Set<LocalCommand> = [.kb, .kick, .kickban]

	static let removingCommands: Set<LocalCommand> = [.unban, .unquiet]

	static let quietCommands: Set<LocalCommand> = [.quiet, .unquiet]
}

extension ServerSession {
	func dispatchChannelModerationCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		guard isLoggedIn else { return }
		var arguments = parsed.arguments
		var nickname = arguments.next()
		let channelName: String
		let channel: Conversation?
		if stringIsChannelName(nickname) {
			channelName = nickname
			channel = findConversation(channelName)
			nickname = arguments.next()
		} else if let targetConversation, targetConversation.isChannel {
			channelName = targetConversation.name
			channel = targetConversation
		} else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
			return
		}
		guard requireArguments(nickname, for: parsed.command) else { return }
		let invocation = ChannelModerationInvocation(
			command: command,
			channelName: channelName,
			channel: channel,
			nickname: nickname,
			remainingArguments: arguments.rest
		)
		guard applyModerationModeIfNeeded(invocation) else { return }
		applyModerationKickIfNeeded(invocation)
	}

	private func applyModerationModeIfNeeded(_ invocation: ChannelModerationInvocation) -> Bool {
		guard ChannelModerationInvocation.modeCommands.contains(invocation.command) else { return true }
		let modeSymbol: ChannelModeSymbol = ChannelModerationInvocation.quietCommands.contains(invocation.command) ? "q" : "b"
		guard supportInfo.modeSymbolIsUserPrefix(modeSymbol) == false else {
			printDebugInformation(String(localized: .IRC.modeIsNotSupported(modeSymbol.description)))
			return false
		}
		guard let banMask = moderationMask(for: invocation) else { return false }
		let removesMode = ChannelModerationInvocation.removingCommands.contains(invocation.command)
		send(.mode, arguments: [invocation.channelName, "\(removesMode ? "-" : "+")\(modeSymbol)", banMask])
		return true
	}

	/// The mask a ban command sets: the member's hostmask in the configured
	/// format, or their account when the command bans by account.
	private func moderationMask(for invocation: ChannelModerationInvocation) -> String? {
		let user = invocation.channel?.findMember(invocation.nickname)?.user
		guard invocation.command == .banaccount else {
			return user.map(banMask(for:)) ?? invocation.nickname
		}
		guard supportInfo.accountExtendedBanNames.isEmpty == false else {
			printDebugInformation(String(localized: .IRC.accountBansAreNotSupported))
			return nil
		}
		guard let account = (user ?? findUser(invocation.nickname))?.account,
		      let mask = supportInfo.accountExtendedBanMask(for: account)
		else {
			printDebugInformation(String(localized: .IRC.accountOfIsNotKnown(invocation.nickname)))
			return nil
		}
		return mask
	}

	private func applyModerationKickIfNeeded(_ invocation: ChannelModerationInvocation) {
		guard ChannelModerationInvocation.kickCommands.contains(invocation.command) else { return }
		let reason = invocation.remainingArguments.isEmpty
			? environment.settings.defaultKickMessage
			: invocation.remainingArguments
		send(.kick, arguments: [invocation.channelName, invocation.nickname, truncatedKickReason(reason)])
	}

	/** A mode change on a channel: either a `/op`-style shorthand, which names one
	 mode letter and reads the rest of the line as nicknames, or `/mode` itself,
	 where the letters are the user's and the server reads them. */
	func dispatchChannelModeCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		guard isLoggedIn else { return }

		let mode: (symbol: ChannelModeSymbol, isSet: Bool)? = switch command {
		case .op: ("o", true)
		case .deop: ("o", false)
		case .halfop: ("h", true)
		case .dehalfop: ("h", false)
		case .voice: ("v", true)
		case .devoice: ("v", false)
		default: nil
		}

		guard let mode else {
			sendModesFromCommandLine(parsed, targetConversation: targetConversation)
			return
		}

		guard supportInfo.modeSymbolIsUserPrefix(mode.symbol) else {
			printDebugInformation(String(localized: .IRC.modeIsNotSupported(mode.symbol.description)))
			return
		}
		var arguments = parsed.arguments
		let channelName = stringIsChannelName(arguments.rest)
			? arguments.next()
			: (targetConversation?.isChannel == true ? targetConversation?.name : nil)
		guard let channelName else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
			return
		}
		guard requireArguments(arguments.rest, for: parsed.command) else { return }
		/* Each change carries its mode string and its nicknames separately, so
		 nothing has to take a joined string back apart: sent whole,
		 `+ooo alice bob carol` was one parameter and opped nobody. */
		guard let change = ModeParser.modeChange(
			symbol: mode.symbol,
			isSet: mode.isSet,
			parameters: arguments.rest.components(separatedBy: .whitespaces)
		) else { return }
		sendModes([change], inChannelNamed: channelName)
	}

	private func sendModesFromCommandLine(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		var arguments = parsed.arguments
		let modeString = arguments.rest
		let usesSelectedTarget = modeString.isEmpty || modeString.hasPrefix("+") || modeString.hasPrefix("-")
		let channelName = usesSelectedTarget
			? (targetConversation?.isChannel == true ? targetConversation?.name : nil)
			: arguments.next()
		guard let channelName else {
			printInvalidSyntaxMessage(for: parsed.command)
			return
		}
		sendModes(arguments.isEmpty ? nil : arguments.rest, withParametersString: nil, inChannelNamed: channelName)
	}
}
