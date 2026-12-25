// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

private enum OutboundTextSuppressionKey: String {
	case potentialFlood = "Input Text Possible Flood Warning"
}

/// What a person typed into the input field: messages, commands and the
/// question asked before a flood of them.
extension ServerSession {
	func inputText(_ input: String, as command: RemoteCommand = .privmsg, destination: ChatItem) {
		inputText(NSAttributedString(string: input), as: command, destination: destination)
	}

	func inputText(_ text: NSAttributedString, as command: RemoteCommand = .privmsg, destination: ChatItem) {
		guard isTerminating == false, text.length > 0 else { return }
		guard OutboundMessageOptions(remoteCommand: command) != nil else {
			assertionFailure("Unsupported outbound text command")
			return
		}

		let source = NSAttributedString(attributedString: text)
		let replyIdentifier = replies.takeForMessage()
		if let conversation = destination as? Conversation,
		   let proposal = multilineProposal(for: source, as: command, in: conversation)
		{
			/* One question replaces the flood warning: the person has been shown
			 how the text will go out and chooses between the ways. */
			requestMultilineChoice(
				proposal,
				text: source,
				as: command,
				in: conversation,
				replyIdentifier: replyIdentifier
			)
			return
		}
		var warningCursor = OutboundInputCursor(source)
		var lineCount = 0
		while lineCount <= MessageFloodLimit.maximumLines, warningCursor.next() != nil {
			lineCount += 1
		}
		let shouldWarn = MessageFloodLimit.admits(lines: lineCount, length: source.length) == false
		if shouldWarn {
			let destinationName = destination.name
			requestConfirmation(Self.potentialFloodAlert, in: destination as? Conversation, isCurrent: { session in
				destination === session || (destination.name == destinationName &&
					session.conversationList.contains { $0 === destination })
			}, perform: { session in
				session.sendInputLines(source, as: command, destination: destination, replyIdentifier: replyIdentifier)
			})
			return
		}
		sendInputLines(source, as: command, destination: destination, replyIdentifier: replyIdentifier)
	}

	func sendInputLines(_ text: NSAttributedString, as command: RemoteCommand, destination: ChatItem,
	                    replyIdentifier: String?)
	{
		var remaining = OutboundInputCursor(text)
		var pendingReply = replyIdentifier
		enqueueOutboundText(conversations: (destination as? Conversation).map { [$0] } ?? []) { [weak destination] session in
			guard let destination, let originalLine = remaining.next() else { return false }
			var line = originalLine
			let source = line.string
			let isPrefixed = source.hasPrefix("/")

			if destination.isSession {
				if isPrefixed {
					line = line.attributedSubstring(fromIndex: 1)
				}
				session.sendCommand(line, completeTarget: false)
				return true
			}

			guard let conversation = destination as? Conversation else {
				assertionFailure("A sidebar destination is either the session itself or a conversation")
				return false
			}

			if isPrefixed, source.hasPrefix("//") == false, line.length > 1 {
				session.performTypedCommand(line.attributedSubstring(fromIndex: 1), in: conversation)
			} else {
				if isPrefixed, line.length > 1 {
					line = line.attributedSubstring(fromIndex: 1)
				}
				/* The first line that is a message carries the reply. A command
				 before it does not use the reply up. */
				session.sendText(line, as: command, to: conversation, replyIdentifier: pendingReply)
				pendingReply = nil
			}
			return true
		}
	}

	/** Carries out a command the reader typed in `conversation`.

	 The handlers run inside this call, so a question one of them asks is
	 asked while the session still names where the command was typed, and is
	 shown there. A command a script, a timer or the connect list runs has no
	 reader behind it and goes straight to `sendCommand`. */
	func performTypedCommand(_ command: NSAttributedString, in conversation: Conversation) {
		let outer = commandConversation
		commandConversation = conversation
		defer { commandConversation = outer }
		sendCommand(command, target: conversation.name)
	}

	/** The confirmation for a message large enough to flood the conversation.

	 Send/Cancel, not Yes/No: the question is whether to send, so the button
	 that does it says so -- and the one that answers Escape says that nothing
	 was sent. */
	static var potentialFloodAlert: AlertRequest {
		AlertRequest(
			title: String(localized: .IRC.messageThatYouAreSending),
			body: String(localized: .IRC.areYouSureYouWant),
			defaultButton: PromptStrings.Action.send,
			alternateButton: PromptStrings.Action.cancel,
			suppressionKey: OutboundTextSuppressionKey.potentialFlood.rawValue,
			style: .warning,
			keywords: [.default: .send, .alternate: .cancel]
		)
	}
}
