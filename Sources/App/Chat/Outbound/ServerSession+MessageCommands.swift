// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Where `dispatchMessageCommand` sends its text.
private enum CommandDestination {
	case sentDirectly
	case refused
	case named(String)
}

/// `/msg` and the commands like it, which name who their text goes to.
extension ServerSession {
	/// An empty ACTION would be dropped by most servers, so it goes out with a
	/// single space instead.
	private static func actionBody(_ body: NSAttributedString) -> NSAttributedString {
		body.length == 0 ? NSAttributedString(string: " ") : body
	}

	func dispatchMessageCommand(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		let silentlyConnecting = isPerformingConnectCommands && config.runConnectCommandsSilently
		guard let policy = OutboundMessageOptions(
			command: parsed.localCommand,
			silentlyConnecting: silentlyConnecting
		) else { return }
		guard isLoggedIn else {
			printDebugInformation(toConsole: String(localized: .IRC.failedToSendDataToServer))
			return
		}

		var cursor = parsed.arguments
		let operatorPrefix: String?
		if policy.isOperatorMessage {
			guard let prefix = supportInfo.statusMessagePrefix(forModeSymbol: "o") else {
				printDebugInformation(String(localized: .IRC.cannotSendOperatorMessageBecause))
				return
			}
			operatorPrefix = prefix
		} else {
			operatorPrefix = nil
		}

		let targetName: String
		switch resolveMessageTarget(cursor: &cursor, policy: policy, targetConversation: targetConversation) {
		case .sentDirectly, .refused:
			return
		case let .named(name):
			targetName = name
		}
		guard requireArguments(targetName, for: parsed.command) else { return }

		let body = cursor.attributedRest
		if body.length == 0, policy.lineType != .action {
			return
		}
		let arguments = Self.actionBody(body)

		/* `#Chat` and `#chat` are one destination under the server's
		 casemapping, and it gets the message once. */
		var namedDestinations: Set<String> = []
		var destinations = targetName.components(separatedBy: ",").filter {
			namedDestinations.insert(supportInfo.casefoldString($0)).inserted
		}
		var destinationToSelect: Conversation?
		if policy.isSecretMessage == false, silentlyConnecting == false,
		   operatorPrefix == nil,
		   groupsTargets(of: policy)
		{
			destinationToSelect = sendToGroupedChannels(arguments, destinations: &destinations, policy: policy)
		}

		for destination in destinations {
			let selected = sendCommandText(
				arguments,
				to: destination,
				operatorPrefix: operatorPrefix,
				policy: policy,
				localCommand: parsed.command,
				silentlyConnecting: silentlyConnecting
			)
			if destinationToSelect == nil, environment.settings.giveFocusOnMessageCommand {
				destinationToSelect = selected
			}
		}
		selectCommandDestination(destinationToSelect)
	}

	/// Who the message goes to. An action in a direct chat is sent from here,
	/// and an action in the console is refused.
	private func resolveMessageTarget(
		cursor: inout CommandArguments,
		policy: OutboundMessageOptions,
		targetConversation: Conversation?
	) -> CommandDestination {
		if policy.isSecretMessage == false, policy.lineType == .action,
		   let targetConversation
		{
			guard targetConversation.isConsole == false else {
				printDebugInformation(String(localized: .IRC.thisCommandCannotBeUsedWithin))
				return .refused
			}
			if targetConversation.isDirectChat {
				// An empty action still has to carry a body onto the wire.
				directConnections.chats.send(Self.actionBody(cursor.attributedRest), as: .privmsgAction, to: targetConversation)
				return .sentDirectly
			}
			return .named(targetConversation.name)
		} else if policy.isOperatorMessage,
		          stringIsChannelName(cursor.rest) == false,
		          targetConversation?.isChannel == true,
		          let targetConversation
		{
			return .named(targetConversation.name)
		} else {
			return .named(cursor.next())
		}
	}

	/** Sends one line to every active channel among `destinations` and takes
	 them out of the list. Returns the channel to select, if any.

	 Channels are found under the server's casemapping, so `#Chat` and
	 `#chat` are one channel: it is grouped once, and every spelling of it
	 is taken out of the per-destination loop. */
	private func sendToGroupedChannels(
		_ arguments: NSAttributedString,
		destinations: inout [String],
		policy: OutboundMessageOptions
	) -> Conversation? {
		var groupedChannels: [Conversation] = []
		var groupedIdentities: Set<ObjectIdentifier> = []
		for destinationName in destinations {
			guard let channel = findConversation(destinationName), channel.isChannel, channel.isActive,
			      groupedIdentities.insert(ObjectIdentifier(channel)).inserted
			else { continue }
			groupedChannels.append(channel)
		}
		guard groupedChannels.count > 1 else { return nil }
		sendText(arguments, as: policy.remoteCommand, toConversations: groupedChannels)
		destinations.removeAll { destinationName in
			findConversation(destinationName).map { groupedIdentities.contains(ObjectIdentifier($0)) } ?? false
		}
		return environment.settings.giveFocusOnMessageCommand ? groupedChannels.first : nil
	}

	private func sendCommandText(
		_ text: NSAttributedString,
		to rawDestination: String,
		operatorPrefix: String?,
		policy: OutboundMessageOptions,
		localCommand: String,
		silentlyConnecting: Bool
	) -> Conversation? {
		let target = MessageTarget(rawDestination, support: supportInfo)
		let prefix = target.statusPrefix ?? operatorPrefix
		let destinationName = target.name
		var conversation = findConversation(destinationName)
		if policy.isSecretMessage == false, conversation == nil, stringIsNickname(destinationName) {
			conversation = chatSession?.createDirectConversation(destinationName, on: self)
		}

		let statusMessageTarget = prefix.flatMap { target.isChannel ? "\($0)\(destinationName)" : nil }
		let wireTarget = statusMessageTarget ?? destinationName
		var cursor = LineCursor(text)
		enqueueOutboundText(conversations: conversation.map { [$0] } ?? []) { session in
			guard let message = cursor.nextLine(forTarget: wireTarget, on: session, with: policy.lineType)
			else { return false }
			let redactedMessage = WireRedaction.redactedServiceMessage(message, sentTo: wireTarget)
			let tags: [String: String]?
			if silentlyConnecting || policy.isSecretMessage {
				/* Its echo would print what was meant to stay unprinted, so a
				 line that cannot be tracked is not sent, nor is the rest. */
				guard let unprintedTags = session.noteUnprintedSend(
					to: destinationName,
					text: message,
					lineType: policy.lineType
				) else {
					session.printDebugInformation(toConsole: ConnectionSafetyStrings.Wire.unprintedLinesHeldBack)
					return false
				}
				tags = unprintedTags
				if silentlyConnecting {
					session.printDebugInformation(
						toConsole: String(localized: .IRC.connectCommandSent(wireTarget, redactedMessage))
					)
				}
			} else if let conversation {
				tags = session.printOutgoing(OutgoingLine(
					text: redactedMessage,
					conversation: conversation,
					policy: policy,
					localCommand: localCommand,
					statusTarget: statusMessageTarget
				))
			} else {
				tags = nil
			}

			let wireMessage = policy.lineType == .action
				? CTCPPayload.action(message)
				: message
			session.sendCommand(policy.remoteCommand, arguments: [wireTarget, wireMessage], tags: tags)
			return true
		}
		return policy.isSecretMessage ? nil : conversation
	}

	private func selectCommandDestination(_ conversation: Conversation?) {
		guard let conversation else { return }
		output?.select(conversation)
	}
}
