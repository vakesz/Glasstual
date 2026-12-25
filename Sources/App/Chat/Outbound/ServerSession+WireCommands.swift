// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	func changeNickname(_ nickname: String) {
		guard isConnected, nickname.isEmpty == false else { return }
		/* `NICKLEN` is a byte budget like the rest, and a server given a longer
		 nickname picks the truncation itself — which for anything but ASCII
		 lands mid-character. */
		send(.nick, arguments: [truncated(nickname, toLimit: supportInfo.maximumNicknameLength)])
	}

	func part(_ channel: Conversation, withComment comment: String? = nil) {
		guard isLoggedIn, channel.isChannel, channel.isActive else { return }
		send(.part, arguments: [channel.name, comment ?? config.normalLeavingComment])
	}

	func sendWho(
		to channel: Conversation,
		hideResponse: Bool = false,
		expiresWithNextSweep: Bool = false,
		sentAt: Date = .now
	) {
		guard channel.isChannel else { return }
		sendWho(
			toChannelNamed: channel.name,
			hideResponse: hideResponse,
			expiresWithNextSweep: expiresWithNextSweep,
			sentAt: sentAt
		)
	}

	func sendWho(
		toChannelNamed channelName: String,
		hideResponse: Bool = false,
		expiresWithNextSweep: Bool = false,
		sentAt: Date = .now
	) {
		guard isLoggedIn, channelName.isEmpty == false else { return }
		if hideResponse {
			requestedCommands.recordWhoRequestOpened(
				for: supportInfo.casefoldString(channelName),
				sentAt: sentAt,
				expiresWithNextSweep: expiresWithNextSweep
			)
		} else {
			requestedCommands.recordWhoRequestOpenedAsVisible(for: supportInfo.casefoldString(channelName))
		}
		if supportInfo.whoxSupported {
			send(.who, arguments: [channelName, "%tcuhnfar,\(ServerQuirks.whoxToken)"])
		} else {
			send(.who, arguments: [channelName])
		}
	}

	func sendWhois(_ nickname: String) {
		guard isLoggedIn, nickname.isEmpty == false else { return }
		send(.whois, arguments: [nickname, nickname])
	}

	func kick(_ nickname: String, in channel: Conversation) {
		guard isLoggedIn, channel.isChannel, channel.isActive, nickname.isEmpty == false else { return }
		send(
			.kick,
			arguments: [channel.name, nickname, truncatedKickReason(environment.settings.defaultKickMessage)]
		)
	}

	/// `reason` cut to `KICKLEN`, telling the user when anything was lost.
	///
	/// The menu and the `/kick` command send the same default message, so they
	/// measure it the same way: a reason the server truncates instead comes back
	/// cut mid-character and with nothing said about it.
	func truncatedKickReason(_ reason: String) -> String {
		truncated(
			reason,
			toLimit: supportInfo.maximumKickLength,
			reporting: { String(localized: .IRC.youHaveExceededTheMaximumKick($0, arg2: $1)) }
		)
	}

	/// `topic` cut to `TOPICLEN`, telling the user when anything was lost.
	func truncatedTopic(_ topic: String) -> String {
		truncated(
			topic,
			toLimit: supportInfo.maximumTopicLength,
			reporting: { String(localized: .IRC.youHaveExceededTheMaximumTopic($0, arg2: $1)) }
		)
	}

	/// `comment` cut to `AWAYLEN`, telling the user when anything was lost.
	func truncatedAwayComment(_ comment: String) -> String {
		truncated(
			comment,
			toLimit: supportInfo.maximumAwayLength,
			reporting: { String(localized: .IRC.youHaveExceededTheMaximumAway($0, arg2: $1)) }
		)
	}

	/// `text` cut to an ISUPPORT byte budget. A limit of zero is the server
	/// naming none, which leaves the text alone.
	func truncated(_ text: String, toLimit limit: UInt) -> String {
		ProtocolLimits.truncated(text, toByteCount: Int(min(limit, UInt(text.utf8.count))))
	}

	private func truncated(
		_ text: String,
		toLimit limit: UInt,
		reporting message: (String, Int) -> String
	) -> String {
		let maximumLength = Int(min(limit, UInt(text.utf8.count)))
		let result = ProtocolLimits.truncated(text, toByteCount: maximumLength)

		if result != text {
			printDebugInformation(message(networkNameAlt, maximumLength))
		}

		return result
	}

	func sendPing(_ token: String) {
		guard isConnected else { return }
		send(.ping, arguments: [token])
	}

	func sendPong(_ token: String) {
		guard isConnected else { return }
		send(.pong, arguments: [token])
	}

	func sendInvite(to nickname: String, toJoin channel: Conversation) {
		guard channel.isChannel else { return }
		sendInvite(to: nickname, toJoinChannelNamed: channel.name)
	}

	func sendInvite(to nickname: String, toJoinChannelNamed channelName: String) {
		guard nickname.isEmpty == false, channelName.isEmpty == false else { return }
		send(.invite, arguments: [nickname, channelName])
	}

	func sendTopic(to topic: String?, in channel: Conversation) {
		guard channel.isChannel, channel.isActive else { return }
		sendTopic(to: topic, inChannelNamed: channel.name)
	}

	func sendTopic(to topic: String?, inChannelNamed channelName: String) {
		guard isLoggedIn, channelName.isEmpty == false else { return }
		var arguments = [channelName]
		if let topic {
			arguments.append(truncatedTopic(topic))
		}
		send(.topic, arguments: arguments)
	}

	func requestChannelList(withArguments arguments: String? = nil) {
		guard isLoggedIn else { return }
		send(.list, arguments: arguments.map { [$0] } ?? [])
	}

	func sendPrivmsg(_ message: String, to conversation: Conversation) {
		sendText(NSAttributedString(string: message), as: .privmsg, to: conversation)
	}
}
