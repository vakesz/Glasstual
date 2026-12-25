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
		guard emoji.isEmpty == false, messageIdentifier.isEmpty == false,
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
		tags["+draft/react"] = emoji
		guard sendTagMessage(tags, toTarget: conversation.name) else { return false }

		deliverReaction(in: tags, fromSender: userNickname, to: conversation)
		return true
	}

	/// Hands a reaction in `tags`, spelled as on the wire, to the view drawing `item`.
	func deliverReaction(in tags: [String: String]?, fromSender sender: String, to item: ChatItem) {
		guard let reaction = tags?["+draft/react"], !reaction.isEmpty,
		      let reactedTo = ReplyTag.identifier(in: tags),
		      !sender.isEmpty
		else { return }

		item.presentation?.noteReaction(reaction, fromNickname: sender, toMessageIdentifier: reactedTo)
	}
}
