// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	/// `/chathistory`: reads the subcommand and sends the request it names.
	func dispatchChatHistoryCommand(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		guard isLoggedIn else { return }
		guard isCapabilityEnabled(.chatHistory) else {
			printDebugInformation(String(localized: .IRC.thisServerDoesNotSupportChat))
			return
		}

		let command: ChatHistoryUserCommand
		do {
			command = try ChatHistoryUserCommand(parsed.arguments) { [weak self] token in
				guard let self else { return false }
				return stringIsChannelName(token) || findConversation(token) != nil
			}
		} catch {
			printChatHistoryCommandError(error)
			return
		}

		runChatHistoryCommand(command, in: targetConversation)
	}

	private func printChatHistoryCommandError(_ error: ChatHistoryUserCommand.ParseError) {
		switch error {
		case .missingSubcommand, .missingReference:
			printDebugInformation(String(localized: .ChatHistory.chatHistoryCommandSyntax))
		case let .unknownSubcommand(subcommand):
			printDebugInformation(String(localized: .ChatHistory.chatHistoryUnknownSubcommand(subcommand)))
		case let .invalidReference(token), let .unexpectedArgument(token):
			printDebugInformation(String(localized: .ChatHistory.chatHistoryInvalidReference(token)))
		}
	}

	/// The conversation a request is about: the one named, or the selected one.
	func chatHistoryCommandConversation(named name: String?, in selected: Conversation?) -> Conversation? {
		let conversation = name.flatMap(findConversation) ?? (name == nil ? selected : nil)
		guard let conversation, conversation.isConsole == false else {
			printDebugInformation(String(localized: .ChatHistory.chatHistoryNoTarget))
			return nil
		}
		return conversation
	}

	/// The name a request goes to: the one typed, which need not be open, or
	/// the selected conversation's.
	private func chatHistoryCommandTarget(named name: String?, in selected: Conversation?) -> String? {
		if let name {
			return name
		}
		return chatHistoryCommandConversation(named: nil, in: selected)?.name
	}

	func runChatHistoryCommand(_ command: ChatHistoryUserCommand, in selected: Conversation?) {
		let limit: (UInt?) -> UInt = { [unowned self] requested in
			ChatHistoryLimit.clamp(requested ?? ChatHistoryPolicy.defaultRequestLimit, serverMaximum: supportInfo.chatHistoryMaximumLines)
		}
		switch command {
		case let .latest(name, reference, requested):
			guard let target = chatHistoryCommandTarget(named: name, in: selected) else { return }
			sendChatHistoryCommand(.latest(target: target, after: reference, limit: limit(requested)))
		case let .before(name, reference, requested):
			guard let conversation = chatHistoryCommandConversation(named: name, in: selected) else { return }
			requestChatHistoryPage(before: reference, limit: requested, in: conversation)
		case let .after(name, reference, requested):
			guard let target = chatHistoryCommandTarget(named: name, in: selected) else { return }
			sendChatHistoryCommand(.after(target: target, reference, limit: limit(requested)))
		case let .around(name, reference, requested):
			/* Around a message in an open conversation is "show me that
			 message": the transcript finds it, asking the server if it must. */
			if case let .messageIdentifier(identifier) = reference,
			   let conversation = name.flatMap(findConversation) ?? (name == nil ? selected : nil),
			   conversation.presentation?.revealMessage(withIdentifier: identifier) == true
			{
				return
			}
			guard let target = chatHistoryCommandTarget(named: name, in: selected) else { return }
			sendChatHistoryCommand(.around(target: target, reference, limit: limit(requested)))
		case let .between(name, first, second, requested):
			guard let target = chatHistoryCommandTarget(named: name, in: selected) else { return }
			sendChatHistoryCommand(.between(target: target, first, second, limit: limit(requested)))
		case let .fill(name):
			guard let conversation = chatHistoryCommandConversation(named: name, in: selected) else { return }
			guard fillChatHistoryGap(in: conversation) else {
				printDebugInformation(
					String(localized: .ChatHistory.chatHistoryNothingMissing(conversation.name)),
					in: conversation
				)
				return
			}
		case let .targets(since, requested):
			let since = since ?? Date(timeIntervalSince1970: config.lastMessageServerTime)
			let count = limit(requested.map { min($0, ChatHistoryTargetsPolicy.requestLimit) })
			guard requestChatHistoryTargets(since: since, reason: .command(limit: Int(count)), limit: count) else {
				printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
				return
			}
		}
	}

	/// Sends a request whose lines arrive as an ordinary replay batch.
	private func sendChatHistoryCommand(_ command: ChatHistoryCommand) {
		do {
			try send(.chathistory, arguments: command.arguments(support: chatHistoryReferenceSupport))
		} catch {
			printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
		}
	}

	/// `before` from the command line goes through the scroll-back path, so
	/// its page is drawn above what is on screen.
	private func requestChatHistoryPage(before reference: ChatHistoryReference, limit: UInt?, in conversation: Conversation) {
		let request: ServerHistoryRequest
		switch reference {
		case let .messageIdentifier(identifier) where chatHistoryReferenceSupport.messageIdentifiers:
			request = ServerHistoryRequest(
				id: UUID(), before: Date(), oldestLineNumber: nil, messageIdentifier: identifier, limit: limit
			)
		case let .timestamp(date) where chatHistoryReferenceSupport.timestamps:
			request = ServerHistoryRequest(id: UUID(), before: date, oldestLineNumber: nil, limit: limit)
		default:
			printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
			return
		}
		guard requestServerHistory(request, in: conversation) else {
			printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
			return
		}
	}
}
