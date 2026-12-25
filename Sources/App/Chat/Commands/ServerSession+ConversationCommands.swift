// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	func dispatchConversationWindowCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		switch command {
		case .clear:
			guard let mainWindow = output else { return }
			if let targetConversation {
				mainWindow.clearContents(of: targetConversation)
			} else {
				mainWindow.clearContents(of: self)
			}
		case .clearall:
			guard let mainWindow = output else { return }
			for session in broadcastTargets(whenAllConnections: environment.settings.clearAllConnections) {
				mainWindow.clearContents(of: session)
				session.conversationList.forEach { mainWindow.clearContents(of: $0) }
			}
		case .close, .remove:
			closeCommandConversation(parsed, targetConversation: targetConversation)
		case .list:
			guard isLoggedIn else { return }
			channelListPresentation?.openChannelList(for: self)
		case .setcolor:
			setColorForCommandNickname(parsed)
		case .goto:
			selectBestMatchingConversation(parsed)
		default:
			assertHandled(command)
		}
	}

	private func selectBestMatchingConversation(_ parsed: ParsedUserCommand) {
		guard let mainWindow = output else { return }
		var arguments = parsed.arguments
		let needle = arguments.next()
		guard requireArguments(needle, for: parsed.command) else { return }
		var bestMatch = mainWindow.selectedItem
		var bestScore: CGFloat = 0
		for session in allSessions {
			for conversation in session.conversationList {
				let score = conversation.name.matchScore(against: needle, lengthPenaltyWeight: 0.1)
				guard score > bestScore else { continue }
				bestMatch = conversation
				bestScore = score
			}
		}
		if let bestMatch {
			mainWindow.select(bestMatch)
		}
	}

	private func closeCommandConversation(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		var arguments = parsed.arguments
		let name = arguments.next()
		if name.isEmpty {
			if let targetConversation {
				chatSession?.destroyConversation(targetConversation)
			}
			return
		}
		guard let conversation = findConversation(name) else {
			printDebugInformation(String(localized: .IRC.cannotFindChannelNamed(name)))
			return
		}
		chatSession?.destroyConversation(conversation)
	}

	private func setColorForCommandNickname(_ parsed: ParsedUserCommand) {
		guard environment.settings.disableNicknameColorHashing == false else {
			printDebugInformation(String(localized: .IRC.thisCommandCannotBeUsedUnless))
			return
		}
		var arguments = parsed.arguments
		let nickname = arguments.next().lowercased()
		guard requireArguments(nickname, for: parsed.command) else { return }
		guard stringIsNickname(nickname) else {
			printDebugInformation(String(localized: .IRC.cannotSetColorForBecause(nickname)))
			return
		}
		let value = arguments.rest.trimmingCharacters(in: .whitespaces)
		guard value.isEmpty else {
			for line in environment.services.configurationCommands?.setNicknameColor(value, for: nickname) ?? [] {
				printDebugInformation(line)
			}
			return
		}
		menu?.showNicknameColorSheet(forNickname: nickname)
	}

	func dispatchConversationCommand(
		_ command: LocalCommand,
		parsed: ParsedUserCommand,
		targetConversation: Conversation?
	) {
		switch command {
		case .query:
			openCommandDirectConversation(parsed)
		case .topicShortcut, .topic:
			guard isLoggedIn else { return }
			setCommandTopic(parsed, targetConversation: targetConversation)
		case .setqueryname:
			retitleCommandDirectConversation(parsed, targetConversation: targetConversation)
		case .whisper:
			dispatchWhisperCommand(parsed, targetConversation: targetConversation)
		default:
			assertHandled(command)
		}
	}

	private func openCommandDirectConversation(_ parsed: ParsedUserCommand) {
		var arguments = parsed.arguments
		let nickname = arguments.next()
		guard requireArguments(nickname, for: parsed.command) else { return }
		guard stringIsNickname(nickname) else {
			printDebugInformation(String(localized: .IRC.oneOrMoreArgumentsAreNot))
			return
		}
		guard let directConversation = findConversationOrCreate(nickname, isDirect: true),
		      let mainWindow = output
		else { return }
		mainWindow.select(directConversation)
		if arguments.isEmpty == false {
			sendText(arguments.attributedRest, as: .privmsg, to: directConversation)
		}
	}

	/// The question asked before a conversation is deleted to make room for a
	/// renamed one. Delete is destructive, so no button is on Return.
	static func existingConversationDeletionRequest(name: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.Deletion.existingConversationTitle(name: name),
			body: PromptStrings.Deletion.warning(for: .conversation),
			defaultButton: PromptStrings.Action.delete,
			alternateButton: PromptStrings.Action.cancel,
			destructiveButton: .default,
			style: .warning,
			keywords: [.default: .delete, .alternate: .cancel]
		)
	}

	private func retitleCommandDirectConversation(_ parsed: ParsedUserCommand, targetConversation: Conversation?) {
		guard let targetConversation, targetConversation.isDirect else {
			printDebugInformation(String(localized: .IRC.thisCommandCanOnlyBeUsedWithAQuery))
			return
		}
		var arguments = parsed.arguments
		let nickname = arguments.next()
		guard requireArguments(nickname, for: parsed.command) else { return }
		guard stringIsNickname(nickname) else {
			printDebugInformation(String(localized: .IRC.oneOrMoreArgumentsAreNot))
			return
		}
		/* The conversation being retitled is what a change of case finds, and it
		 is not the other conversation the prompt offers to delete. */
		if let existingConversation = findConversation(nickname), existingConversation !== targetConversation {
			/* Delete/Cancel, not Yes/No: the button says what accepting does, and
			 the destructive role is what tints it and tells VoiceOver the
			 existing conversation is not coming back. */
			let originalName = targetConversation.name
			requestConfirmation(
				Self.existingConversationDeletionRequest(name: existingConversation.name),
				in: targetConversation,
				isCurrent: { session in
					session.conversationList.contains { $0 === targetConversation }
						&& targetConversation.name == originalName
						&& session.findConversation(nickname) === existingConversation
				},
				perform: { session in
					session.chatSession?.destroyConversation(existingConversation)
					session.retitleDirectConversation(targetConversation, from: originalName, to: nickname)
				}
			)
			return
		}
		retitleDirectConversation(targetConversation, from: targetConversation.name, to: nickname)
	}
}
