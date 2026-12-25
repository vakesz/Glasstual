// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	@discardableResult
	func sendReaction(
		_ emoji: String,
		toMessageIdentifier messageIdentifier: String,
		in conversation: Conversation
	) -> Bool {
		send(.added(emoji), toMessageIdentifier: messageIdentifier, in: conversation)
	}

	/// Takes back a reaction the user added to a message.
	@discardableResult
	func withdrawReaction(
		_ emoji: String,
		fromMessageIdentifier messageIdentifier: String,
		in conversation: Conversation
	) -> Bool {
		send(.withdrawn(emoji), toMessageIdentifier: messageIdentifier, in: conversation)
	}

	/** Sends `change` and shows it at once. A server that echoes messages
	 repeats it, which changes nothing the second time. */
	private func send(
		_ change: ReactionChange,
		toMessageIdentifier messageIdentifier: String,
		in conversation: Conversation
	) -> Bool {
		guard change.emoji.isEmpty == false, messageIdentifier.isEmpty == false,
		      isLoggedIn, isTerminating == false, isQuitting == false, isDisconnecting == false,
		      conversation.isConsole == false, conversation.isActive,
		      conversation.associatedSession === self,
		      conversationList.contains(where: { $0 === conversation })
		else {
			return false
		}

		/* Either spelling of the reply tag says which message this reacts to, so
		 one the server denies is left out. Without any the reaction points at
		 nothing and is not sent. */
		var tags = ReplyTag.tags(for: messageIdentifier).filter { isClientTagPermitted($0.key) }
		guard tags.isEmpty == false else { return false }
		tags[change.tag.name] = change.tag.value
		guard sendTagMessage(tags, toTarget: conversation.name) else { return false }

		deliverReaction(in: tags, fromSender: userNickname, to: conversation)
		return true
	}

	/** Hands a reaction added or withdrawn in `tags`, spelled as on the wire, to
	 the view drawing `item`, which also keeps it in the history. Without a view
	 the history takes it directly. */
	func deliverReaction(
		in tags: [String: String]?, fromSender sender: String, to item: ChatItem,
		at date: Date = Date(), isReplayed: Bool = false
	) {
		guard let change = ReactionChange(tags: tags),
		      let reactedTo = ReplyTag.identifier(in: tags),
		      !sender.isEmpty
		else { return }

		let update = ReactionUpdate(
			action: .reaction(change), nickname: sender, date: date, isReplayed: isReplayed,
			caseMapping: supportInfo.caseMapping
		)
		if let presentation = item.presentation {
			presentation.noteReaction(update, toMessageIdentifier: reactedTo)
		} else {
			environment.services.scrollback.updateReactions(update, toMessage: reactedTo, inView: item.uniqueIdentifier)
		}
	}

	/// The reactions of somebody who changed nickname are theirs under the new
	/// one, in every conversation that shows them.
	func renameReactor(from oldNickname: String, to newNickname: String, at date: Date) {
		let update = ReactionUpdate(
			action: .renamed(to: newNickname), nickname: oldNickname, date: date, caseMapping: supportInfo.caseMapping
		)
		for conversation in conversationList {
			conversation.presentation?.noteReactorRenamed(update)
		}
	}
}
