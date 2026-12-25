// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

enum ServerErrorPolicy {
	static func cancelsReconnect(forError message: String) -> Bool {
		guard message.hasPrefix(ServerQuirks.LinkClosed.prefix) else { return false }
		return message.hasSuffix(ServerQuirks.LinkClosed.excessFlood)
			|| message.hasSuffix(ServerQuirks.LinkClosed.sendQueueExceeded)
	}
}

extension ServerSession {
	func receiveError(_ message: Message) {
		let text = message.sequence
		if ServerErrorPolicy.cancelsReconnect(forError: text) {
			addDisconnectCallback { [weak self] in self?.cancelReconnect() }
		}
		accountRequirement.receiveError()
		printError(text, asCommand: message.command)
	}

	func receiveStandardReply(_ message: Message) {
		guard message.params.count >= 3 else { return }
		let command = message.params[0]
		let code = message.params[1]
		let description = message.params.last ?? ""
		if message.remoteCommand == .fail, RemoteCommand(wireName: command) == .chathistory,
		   !chatHistory.requests.receiveFailure(message)
		{
			return
		}

		if message.remoteCommand == .fail, RemoteCommand(wireName: command) == .bouncer {
			receiveBouncerFailure(message)
		}

		accountRequirement.receiveFailure(message)
		if accountRegistration.receiveFailure(message) || metadata.receiveFailure(message) {
			return
		}

		if message.remoteCommand == .fail, RemoteCommand(wireName: command) == .redact {
			receiveRedactionFailure(message)
			return
		}

		let channel: Conversation? = if message.params.count > 3, stringIsChannelName(message.params[2]) {
			findConversation(message.params[2])
		} else {
			nil
		}
		let text: String
		let lineType: ChatLineKind
		switch message.remoteCommand {
		case .fail:
			text = String(localized: .IRC.standardRepliesFailWarn(command, code, description))
			lineType = .debug
		case .warn:
			text = String(localized: .IRC.warn(command, code, description))
			lineType = .notice
		default:
			text = String(localized: .IRC.standardRepliesFailWarnNote(command, code, description))
			lineType = .notice
		}
		guard applyMessageRules(to: message, text: text, destination: channel) else { return }
		print(text, by: nil, in: channel, as: lineType, command: message.command, receivedAt: message.receivedAt)
	}
}
