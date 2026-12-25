// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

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

	/// Hands a reaction added or withdrawn in `tags`, spelled as on the wire, to
	/// the view drawing `item`.
	func deliverReaction(in tags: [String: String]?, fromSender sender: String, to item: ChatItem) {
		guard let change = ReactionChange(tags: tags),
		      let reactedTo = ReplyTag.identifier(in: tags),
		      !sender.isEmpty
		else { return }

		switch change {
		case let .added(emoji):
			item.presentation?.noteReaction(emoji, fromNickname: sender, toMessageIdentifier: reactedTo)
		case let .withdrawn(emoji):
			item.presentation?.noteReactionWithdrawal(emoji, fromNickname: sender, toMessageIdentifier: reactedTo)
		}
	}
}
