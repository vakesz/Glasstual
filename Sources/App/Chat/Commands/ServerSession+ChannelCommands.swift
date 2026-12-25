// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchChannelLifecycleCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		switch command {
		case .j, .join:
			guard isLoggedIn else { return }
			joinCommandChannel(parsed, targetConversation: targetConversation)
		case .joinRandom:
			guard isLoggedIn else { return }
			joinRandomDebugChannels(parsed)
		case .cycle, .hop, .rejoin:
			guard isLoggedIn else { return }
			guard let targetConversation, targetConversation.isChannel else {
				printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
				return
			}
			part(targetConversation)
			forceJoinChannel(targetConversation.name, password: targetConversation.secretKey)
		case .leave, .part:
			guard isLoggedIn else { return }
			partCommandChannel(parsed, targetConversation: targetConversation)
		case .invite:
			inviteCommandNicknames(parsed, targetConversation: targetConversation)
		default:
			assertHandled(command)
		}
	}

	private func joinCommandChannel(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		var arguments = parsed.arguments
		let channelName: String
		if arguments.isEmpty {
			guard let targetConversation, targetConversation.isChannel else {
				printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
				return
			}
			channelName = targetConversation.name
		} else {
			let requestedChannelName = arguments.next()
			guard requireArguments(requestedChannelName, for: parsed.command) else { return }
			channelName = stringIsChannelNameOrZero(requestedChannelName)
				? requestedChannelName
				: "#\(requestedChannelName)"
		}
		joinUnlistedChannelsAndSelectBestMatch(channelName, passwords: arguments.rest)
	}

	private func joinRandomDebugChannels(_ parsed: ParsedUserCommand) {
		var arguments = parsed.arguments
		let requestedCount = Int(arguments.next()) ?? 1
		// Bounded so that a typo cannot turn into a self-inflicted flood.
		let maximumCount = 20
		let count = min(max(1, requestedCount), maximumCount)
		for _ in 0 ..< count {
			send(.join, arguments: ["#debug-channel-\(UInt32.random(in: 0 ..< 9_999_999))"])
		}
	}

	private func partCommandChannel(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		var arguments = parsed.arguments
		let explicitChannel = stringIsChannelName(arguments.rest) ? arguments.next() : nil
		if explicitChannel == nil, let targetConversation, targetConversation.isChannel == false {
			chatSession?.destroyConversation(targetConversation)
			return
		}
		guard let channelName = explicitChannel ?? targetConversation?.name else { return }
		let reason = arguments.isEmpty ? config.normalLeavingComment : arguments.rest
		send(.part, arguments: [channelName, reason])
	}

	private func inviteCommandNicknames(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		guard isLoggedIn else { return }
		let arguments = parsed.arguments
		guard requireArguments(arguments, for: parsed.command) else { return }
		var nicknames = arguments.rest.components(separatedBy: .whitespaces)
		let channelName: String?
		if let lastArgument = nicknames.last, stringIsChannelName(lastArgument) {
			channelName = lastArgument
			nicknames.removeLast()
		} else {
			channelName = targetConversation?.isChannel == true ? targetConversation?.name : nil
		}
		guard let channelName else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
			return
		}
		let invitees = nicknames.filter { $0.isEmpty == false }
		if invitees.isEmpty || invitees.contains(where: { stringIsNickname($0) == false }) {
			printDebugInformation(String(localized: .IRC.oneOrMoreArgumentsAreNot))
		}
		for nickname in invitees where stringIsNickname(nickname) {
			send(.invite, arguments: [nickname, channelName])
		}
	}

	func setCommandTopic(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		var arguments = parsed.arguments
		let channelName = stringIsChannelName(arguments.rest)
			? arguments.next()
			: (targetConversation?.isChannel == true ? targetConversation?.name : nil)
		guard let channelName else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsed))
			return
		}
		let topic = arguments.attributedRest.stringFormattedForIRC
		guard topic.isEmpty == false else {
			send(.topic, arguments: [channelName])
			return
		}
		sendTopic(to: topic, inChannelNamed: channelName)
	}
}
