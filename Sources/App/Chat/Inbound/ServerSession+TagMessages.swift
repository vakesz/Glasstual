// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// `TAGMSG`: typing notices, and reactions added and withdrawn.
extension ServerSession {
	func receiveTagMessage(_ message: Message) {
		guard let wireTarget = message.params.first else { return }
		let target = MessageTarget(wireTarget, support: supportInfo)
		// An account from old history says nothing about who holds the name now.
		if message.isReplayed == false {
			updateUserIdentity(fromMessageTags: message)
		}

		let sender = message.senderNickname ?? ""
		let clientTags = IdentityPolicy.clientTags(from: message.messageTags ?? [:])
		if clientTags["typing"] == nil {
			clearTyping(for: message)
		}
		guard !clientTags.isEmpty else { return }

		if let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:)) {
			guard (target.isChannel ? ignore.ignorePublicMessages : ignore.ignorePrivateMessages) == false else { return }
		}

		/* Folded the way the server folds nicknames, so our own TAGMSG echoed
		 back under a different casing is still ours and is filed with the
		 person it was sent to. */
		let senderIsMyself = sender.isEmpty == false && nicknameIsMyself(sender)
		let peer = target.isChannel || sender.isEmpty || senderIsMyself ? target.name : sender
		let conversation = peer.isEmpty ? nil : findConversation(peer)

		// Typing state expires against the local clock, so it is stamped with
		// the local clock too: message.receivedAt carries the server's
		// server-time tag, and any skew there makes indicators vanish
		// instantly or linger forever. Replayed history must not resurrect a
		// typing indicator at all.
		if let typing = clientTags["typing"],
		   let conversation,
		   !senderIsMyself,
		   environment.settings.displayTypingNotifications,
		   message.isReplayed == false
		{
			typingTracker.noteTypingState(
				TypingTracker.state(forTagValue: typing),
				fromNickname: sender,
				in: conversation,
				at: Date()
			)
		}

		/* A TAGMSG has no presentation destination until the conversation it is
		 addressed to exists. In particular, typing tags must not create UI
		 implicitly. */
		guard let conversation else { return }
		deliverReaction(
			in: message.messageTags, fromSender: sender, to: conversation,
			at: message.receivedAt, isReplayed: message.isReplayed
		)
		/* What a rule does, it did when the message first arrived. */
		if message.isReplayed == false {
			applyMessageRules(to: message)
		}
	}
}
