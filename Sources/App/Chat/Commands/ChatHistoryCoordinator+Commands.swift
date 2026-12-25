// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ChatHistoryCoordinator {
	/// `/chathistory`: reads the subcommand and sends the request it names.
	func perform(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		guard let host, host.isLoggedIn else { return }
		guard host.isCapabilityEnabled(.chatHistory) else {
			host.printDebugInformation(String(localized: .IRC.thisServerDoesNotSupportChat))
			return
		}

		let command: ChatHistoryUserCommand
		do {
			command = try ChatHistoryUserCommand(parsed.arguments) { token in
				host.supportInfo.isChannelName(token) || host.findConversation(token) != nil
			}
		} catch {
			printParseError(error, on: host)
			return
		}

		run(command, in: targetConversation, on: host)
	}

	private func printParseError(_ error: ChatHistoryUserCommand.ParseError, on host: any ChatHistoryHost) {
		switch error {
		case .missingSubcommand, .missingReference:
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryCommandSyntax))
		case let .unknownSubcommand(subcommand):
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryUnknownSubcommand(subcommand)))
		case let .invalidReference(token), let .unexpectedArgument(token):
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryInvalidReference(token)))
		}
	}

	/// The conversation a request is about: the one named, or the selected one.
	private func conversation(
		named name: String?,
		or selected: Conversation?,
		on host: any ChatHistoryHost
	) -> Conversation? {
		let conversation = name.flatMap(host.findConversation) ?? (name == nil ? selected : nil)
		guard let conversation, conversation.isConsole == false else {
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryNoTarget))
			return nil
		}
		return conversation
	}

	/// The name a request goes to: the one typed, which need not be open, or
	/// the selected conversation's.
	private func target(named name: String?, or selected: Conversation?, on host: any ChatHistoryHost) -> String? {
		if let name {
			return name
		}
		return conversation(named: nil, or: selected, on: host)?.name
	}

	private func run(_ command: ChatHistoryUserCommand, in selected: Conversation?, on host: any ChatHistoryHost) {
		switch command {
		case let .latest(name, reference, limit):
			guard let target = target(named: name, or: selected, on: host) else { return }
			send(.latest(target: target, after: reference, limit: requests.pageLimit(limit)), on: host)
		case let .before(name, reference, limit):
			guard let conversation = conversation(named: name, or: selected, on: host) else { return }
			requestPage(before: reference, limit: limit, in: conversation, on: host)
		case let .after(name, reference, limit):
			guard let target = target(named: name, or: selected, on: host) else { return }
			send(.after(target: target, reference, limit: requests.pageLimit(limit)), on: host)
		case let .around(name, reference, limit):
			/* Around a message in an open conversation is "show me that
			 message": the transcript finds it, asking the server if it must. */
			if case let .messageIdentifier(identifier) = reference,
			   let conversation = name.flatMap(host.findConversation) ?? (name == nil ? selected : nil),
			   conversation.presentation?.revealMessage(withIdentifier: identifier) == true
			{
				return
			}
			guard let target = target(named: name, or: selected, on: host) else { return }
			send(.around(target: target, reference, limit: requests.pageLimit(limit)), on: host)
		case let .between(name, first, second, limit):
			guard let target = target(named: name, or: selected, on: host) else { return }
			send(.between(target: target, first, second, limit: requests.pageLimit(limit)), on: host)
		case let .fill(name):
			guard let conversation = conversation(named: name, or: selected, on: host) else { return }
			guard fillGap(in: conversation) else {
				host.printDebugInformation(
					String(localized: .ChatHistory.chatHistoryNothingMissing(conversation.name)),
					in: conversation,
					asCommand: ChatLineFormat.defaultCommand
				)
				return
			}
		case let .targets(since, limit):
			let since = since ?? Date(timeIntervalSince1970: host.newestSeenServerTime)
			let count = requests.pageLimit(limit.map { min($0, ChatHistoryTargetsPolicy.requestLimit) })
			guard requestTargets(since: since, reason: .command(limit: Int(count)), limit: count) else {
				host.printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
				return
			}
		}
	}

	/// Sends a request whose lines arrive as an ordinary replay batch.
	private func send(_ command: ChatHistoryCommand, on host: any ChatHistoryHost) {
		do {
			try host.send(.chathistory, arguments: command.arguments(support: requests.referenceSupport))
		} catch {
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
		}
	}

	/// `before` from the command line goes through the scroll-back path, so
	/// its page is drawn above what is on screen.
	private func requestPage(
		before reference: ChatHistoryReference,
		limit: UInt?,
		in conversation: Conversation,
		on host: any ChatHistoryHost
	) {
		let support = requests.referenceSupport
		let request: ServerHistoryRequest
		switch reference {
		case let .messageIdentifier(identifier) where support.messageIdentifiers:
			request = ServerHistoryRequest(
				id: UUID(), before: Date(), oldestLineNumber: nil, messageIdentifier: identifier, limit: limit
			)
		case let .timestamp(date) where support.timestamps:
			request = ServerHistoryRequest(id: UUID(), before: date, oldestLineNumber: nil, limit: limit)
		default:
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
			return
		}
		guard requests.requestPage(request, in: conversation) else {
			host.printDebugInformation(String(localized: .ChatHistory.chatHistoryReferenceUnsupported))
			return
		}
	}
}
