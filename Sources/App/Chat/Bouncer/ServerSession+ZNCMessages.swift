// Copyright (c) 2011 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/// The rewriting of what ZNC's `buffextras`, `playback` and `status` modules
/// send as ordinary chat.
extension ServerSession {
	/** The line as the rest of the session should see it, or `nil` to drop it.

	 ZNC's `buffextras` module replays joins, parts, mode changes and the rest
	 as ordinary `PRIVMSG` text, and its `playback` module announces when it has
	 cleared a buffer. Both are turned back into what they describe here, before
	 anything else in the session reads the message. */
	func interceptZNCServerInput(_ message: Message) -> Message? {
		guard znc.isConnected, message.remoteCommand == .privmsg, message.params.count == 2,
		      let sender = message.senderNickname else { return message }
		if nickname(sender, isZNCUser: "buffextras") {
			return interceptZNCBufferExtras(message)
		}
		if nickname(sender, isZNCUser: "playback") {
			return interceptZNCPlayback(message)
		}
		return message
	}

	private func interceptZNCPlayback(_ message: Message) -> Message? {
		guard isCapabilityEnabled(.zncPlaybackModule) else { return message }
		let body = message.params[1]
		if body.hasPrefix("The playback buffer for ["),
		   body.contains("] channels matching ["),
		   body.hasSuffix("] has been cleared.")
		{
			return nil
		}
		return message
	}

	/// ZNC writes a `*status` notice when the bouncer loses its own connection
	/// to IRC. Every channel is then parted as far as the network is concerned,
	/// so they are deactivated rather than left looking joined.
	func handleZNCStatusNotice(_ message: Message) {
		guard znc.isConnected, message.remoteCommand == .privmsg,
		      let sender = message.senderNickname, nickname(sender, isZNCUser: "status"),
		      message.sequence.hasPrefix("Disconnected from IRC")
		else { return }

		for conversation in conversationList where conversation.isActive && conversation.name.hasPrefix("~#") == false {
			conversation.deactivate()
		}
		output?.sidebarNeedsRefresh()
	}

	// MARK: - buffextras

	private func interceptZNCBufferExtras(_ message: Message) -> Message? {
		var parameters = message.params
		var body = CommandTokenizer(parameters[1].normalizingSpaces)
		let hostmask = body.nextToken()
		guard hostmask.isEmpty == false else { return message }

		let sender: Prefix
		/* The protocol maximum rather than the network's NICKLEN: a replayed
		 line is about whoever the bouncer recorded, on whatever network it was
		 connected to then, which is not necessarily this one. It is read the way
		 an inbound prefix is, so an odd username still names the person rather
		 than the server; a server name has no "!". */
		if let user = Prefix.user(parsing: hostmask, maximumNicknameLength: defaultHostmaskNicknameLength) {
			guard user.nickname != userNickname else { return nil }
			sender = user
		} else {
			sender = .server(name: hostmask)
		}

		let text = String(body.remainder)
		guard let replay = Self.replayedEvent(in: text) else {
			guard text.hasPrefix("changed the topic to: ") == false else { return nil }
			return applyingBufferExtras(to: message, sender: sender, command: nil, parameters: parameters)
		}

		parameters.remove(at: 1)
		parameters.append(contentsOf: replay.parameters)
		return applyingBufferExtras(
			to: message,
			sender: sender,
			command: replay.command,
			parameters: parameters
		)
	}

	private func applyingBufferExtras(
		to message: Message,
		sender: Prefix,
		command: RemoteCommand?,
		parameters: [String]
	) -> Message {
		var rewritten = message
		rewritten.sender = sender
		if let command {
			rewritten.rewrite(as: command)
		}
		rewritten.params = parameters
		rewritten.isPrintOnlyMessage = true
		return rewritten
	}

	/// The IRC event one line of `buffextras` text describes, and the parameters
	/// that replace the text.
	private static func replayedEvent(in text: String) -> (command: RemoteCommand, parameters: [String])? {
		if text == "joined" {
			return (.join, [])
		}
		if let match = text.wholeMatch(of: /is now known as (\S+)/) {
			return (.nick, [String(match.1)])
		}
		if let match = text.wholeMatch(of: /parted with message: \[(.*)\]|parted: (.*)/) {
			return (.part, [String(match.1 ?? match.2 ?? "")])
		}
		if let match = text.wholeMatch(of: /quit with message: \[(.*)\]|quit: (.*)/) {
			return (.quit, [String(match.1 ?? match.2 ?? "")])
		}
		if let match = text.wholeMatch(of: /kicked (\S+) with reason: (.*)|kicked (\S+) Reason: \[(.*)\]/) {
			/* A group that did not take part in the match is not reported at
			 all, and an empty reason is no reason: the KICK handler reads a
			 missing third parameter as no comment. */
			let captures = [match.1, match.2, match.3, match.4].compactMap { $0.map(String.init) }
			return (.kick, Array(captures.filter { $0.isEmpty == false }.prefix(2)))
		}
		if let match = text.wholeMatch(of: /set mode: (\S+)(.*)/) {
			/* The mode string and each of its arguments are separate IRC
			 parameters. Joining them made "+ov nick1 nick2" one parameter,
			 which the MODE handler cannot read. */
			let arguments = String(match.2)
				.trimmingCharacters(in: .whitespaces)
				.components(separatedBy: " ")
				.filter { $0.isEmpty == false }
			return (.mode, [String(match.1)] + arguments)
		}
		return nil
	}
}
