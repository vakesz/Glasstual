// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	/** Whether one line may name several channels.

	 The server has to say it takes more than one target. A label answers one
	 line with one echo, so while messages are labelled every channel gets a
	 line of its own and each delivery is tracked. */
	func groupsTargets(of policy: OutboundMessageOptions) -> Bool {
		supportInfo.groupsMultipleTargets(forCommand: policy.remoteCommand.wireName)
			&& labeledResponseTrackingEnabled() == false
	}

	/// Sends `text` to `conversation`, one message for each line. The first one
	/// answers the message `replyIdentifier` names.
	func sendText(
		_ text: NSAttributedString,
		as command: RemoteCommand,
		to conversation: Conversation,
		replyIdentifier: String? = nil
	) {
		guard text.length > 0 else { return }
		guard conversation.isConsole == false else {
			printDebugInformation(String(localized: .IRC.messagesCannotBeSent), in: conversation)
			return
		}
		guard conversation.isDirectChat == false else {
			directConnections.chats.send(text, as: command, to: conversation)
			return
		}
		guard let policy = OutboundMessageOptions(remoteCommand: command) else { return }

		typingSender.messageSent(in: conversation)
		var replyIdentifier = isCapabilityEnabled(.messageTags) ? replyIdentifier : nil

		var cursor = OutboundTextCursor(text)
		enqueueOutboundText(conversations: [conversation]) { session in
			guard let message = cursor.next(for: conversation.name, on: session, as: policy.lineType) else {
				return false
			}
			let tags = session.printOutgoing(OutgoingLine(
				text: WireRedaction.redactedServiceMessage(message, sentTo: conversation.name),
				conversation: conversation,
				policy: policy,
				replyIdentifier: replyIdentifier
			))
			replyIdentifier = nil
			let wireMessage = policy.lineType == .action ? CTCPPayload.action(message) : message
			session.sendCommand(policy.remoteCommand, arguments: [conversation.name, wireMessage], tags: tags)
			return true
		}
	}

	func sendText(_ text: NSAttributedString, as command: RemoteCommand, toConversations conversations: [Conversation]) {
		guard text.length > 0, conversations.isEmpty == false,
		      let policy = OutboundMessageOptions(remoteCommand: command) else { return }
		/* A direct conversation is never grouped even where the server would take
		 the targets, because the transcript the user reads is per-conversation. */
		let groupsTargets = groupsTargets(of: policy)
		let targetLimit = supportInfo.maximumTargets(forCommand: policy.remoteCommand.wireName)
		var groupedChannels: [Conversation] = []
		for conversation in conversations {
			if groupsTargets, conversation.isChannel {
				groupedChannels.append(conversation)
			} else {
				sendText(text, as: command, to: conversation)
			}
		}

		guard groupedChannels.isEmpty == false else { return }
		/* The target list gets at most half of the line, so that however many
		 channels the server takes there is room left for the message. */
		let targetGroups = WireBatching.chunkTargets(
			groupedChannels.map(\.name),
			limit: targetLimit,
			budget: outboundParameterBudget(forCommand: policy.remoteCommand.wireName, fixedArguments: []) / 2
		)
		var groupOffset = 0
		var groupIndex = 0
		let source = NSAttributedString(attributedString: text)
		var cursor = OutboundTextCursor(source)
		enqueueOutboundText(conversations: groupedChannels) { session in
			while groupIndex < targetGroups.count {
				let targetGroup = targetGroups[groupIndex]
				let groupChannels = Array(groupedChannels[groupOffset ..< groupOffset + targetGroup.count])
				let targetList = targetGroup.joined(separator: ",")
				if let message = cursor.next(for: targetList, on: session, as: policy.lineType) {
					// The server echoes a grouped line once for each target, so
					// each channel shows it on the same terms as a line of its own.
					for channel in groupChannels {
						_ = session.printOutgoing(OutgoingLine(
							text: WireRedaction.redactedServiceMessage(message, sentTo: channel.name),
							conversation: channel,
							policy: policy
						))
					}
					let wireMessage = policy.lineType == .action
						? CTCPPayload.action(message)
						: message
					session.send(policy.remoteCommand, arguments: [targetList, wireMessage])
					return true
				}
				groupIndex += 1
				groupOffset += targetGroup.count
				cursor = OutboundTextCursor(source)
			}
			return false
		}
	}
}
