// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A user of the session changed nickname, the local user included.
struct ServerSessionNicknameChanged: NotificationCenter.MainActorMessage {
	typealias Subject = ServerSession

	nonisolated static let name = Notification.Name("Glasstual.serverSessionUserNicknameChanged")

	private static let oldNicknameKey = "oldNickname"
	private static let newNicknameKey = "newNickname"

	let subject: ServerSession
	let oldNickname: String
	let newNickname: String

	@MainActor func post(on center: NotificationCenter = .default) {
		center.post(self, subject: subject)
	}

	static func makeMessage(_ notification: Notification) -> Self? {
		guard let subject = notification.object as? ServerSession,
		      let oldNickname = notification.userInfo?[oldNicknameKey] as? String,
		      let newNickname = notification.userInfo?[newNicknameKey] as? String
		else { return nil }
		return Self(subject: subject, oldNickname: oldNickname, newNickname: newNickname)
	}

	static func makeNotification(_ message: Self) -> Notification {
		Notification(
			name: name,
			object: message.subject,
			userInfo: [oldNicknameKey: message.oldNickname, newNicknameKey: message.newNickname]
		)
	}
}

extension ServerSession {
	func receiveNick(_ message: Message) {
		guard !message.params.isEmpty, let oldNickname = message.senderNickname else { return }
		let printOnly = message.isPrintOnlyMessage
		let layout = PrintOnlyLayout(message)
		let conversationName = layout.conversationName
		guard let newNickname = layout.payload, oldNickname != newNickname else { return }
		if !printOnly, !message.isReplayed {
			// The old identity is gone; a new typing tag can establish the new one.
			typingTracker.removeNickname(oldNickname)
		}
		let isLocalUser = nicknameIsMyself(oldNickname)
		let oldIgnore = isLocalUser ? nil : message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))

		if !printOnly {
			if isLocalUser {
				userNickname = newNickname
				if registration.nicknameRetry.sentNickname != nil {
					registration.nicknameRetry.sentNickname = newNickname
				}
				/* A nickname the session now holds is the retry sequence resolved,
				 whether the session asked for it or the user did. Leaving the count
				 where it was is what would keep the ceiling in force for the rest of
				 the session. */
				registration.nicknameRetry.attempt = 0
				output?.updateTitle(for: self)
			} else {
				if let oldIgnore {
					presence.updateStatus(for: oldIgnore, message: message)
				}
				if let newEntry = findUserTrackingAddressBookEntry(forNickname: newNickname) {
					presence.updateStatus(for: newEntry, message: message)
				}
			}
		}
		/* A replayed rename is a record of who somebody was. Observers follow
		 people who are here now, a file transfer's peer among them. */
		if !printOnly, !message.isReplayed {
			ServerSessionNicknameChanged(
				subject: self, oldNickname: oldNickname, newNickname: newNickname
			).post()
		}
		xdcc.noteNicknameChange(from: oldNickname, to: newNickname, message: message)
		let user = printOnly ? nil : findUser(oldNickname)
		if !printOnly, user == nil {
			return
		}
		let text = isLocalUser
			? String(localized: .IRC.youreNowKnown(newNickname))
			: String(localized: .IRC.isNowKnown(oldNickname, newNickname))

		var actedRules: Set<String> = []
		func process(_ conversation: Conversation) {
			var membership: MessageRuleSubject.Membership?
			if !printOnly, let user {
				if conversation.isChannel {
					guard let member = userAssociated(user, with: conversation) else { return }
					// The list already has the member under the new nickname.
					membership = .init(member)
					conversation.memberInfo?.resortMember(member)
				} else if conversation.isDirect {
					guard casefoldNickname(oldNickname) == casefoldNickname(conversation.name) else { return }
					renameDirectConversation(conversation, from: oldNickname, to: newNickname)
				} else {
					return
				}
			}
			if conversation.isChannel {
				let canPrint = applyMessageRules(
					to: message,
					text: newNickname,
					destination: conversation,
					membership: membership,
					authorIsMyself: isLocalUser,
					actedRules: &actedRules
				) && printsGeneralEvent(isLocalUser: isLocalUser, in: conversation, ignoring: oldIgnore)
				guard canPrint else { return }
			}
			print(text, by: nil, in: conversation, as: .nick, command: message.command, receivedAt: message.receivedAt)
		}

		if printOnly {
			guard let conversationName, let conversation = findConversation(conversationName) else { return }
			process(conversation)
		} else if let user {
			/* Resolved before the walk: renaming the query changes the name index. */
			let direct = directConversation(named: oldNickname)
			rename(user, to: newNickname)
			relatedChannels(of: user).forEach(process)
			if let direct {
				process(direct)
			}
		}
	}

	/** Follows the direct conversation with `oldNickname` onto the name its peer
	 just took.

	 Two direct conversations cannot share a name, so a rename into a nickname
	 that already has one open has to pick a winner, and the winner is the
	 conversation that is already called `newNickname`: it is the one the sidebar
	 shows under that name, the one the user has been reading, and the one the
	 server is already watching. The renamed conversation keeps its transcript
	 under the old nickname and is closed: drawn as offline, and its watch entry
	 released, because the person it was with is not there any more and the
	 nickname may come to belong to somebody else. */
	private func renameDirectConversation(
		_ directConversation: Conversation,
		from oldNickname: String,
		to newNickname: String
	) {
		/* A rename that only changes case finds the conversation itself under the
		 new name, and is no collision. */
		guard let existing = findConversation(newNickname), existing !== directConversation else {
			retitleDirectConversation(directConversation, from: oldNickname, to: newNickname)
			return
		}

		presence.stopTrackingDirectPeer(oldNickname)
		presence.applyPresence(false, to: directConversation)
		output?.sidebarNeedsRefresh()

		if existing.isDirect {
			presence.applyPresence(true, to: existing)
		}
	}

	/** Puts `directConversation` under `newNickname`, and moves the server's
	 watch entry for its peer along with it.

	 The one rename both a peer's NICK and `/setqueryname` go through, so that
	 the row keeps following its peer whichever of them renamed it. */
	func retitleDirectConversation(
		_ directConversation: Conversation,
		from oldNickname: String,
		to newNickname: String
	) {
		let peerChanged = casefoldNickname(oldNickname) != casefoldNickname(newNickname)

		if peerChanged {
			presence.stopTrackingDirectPeer(oldNickname)
		}

		directConversation.name = newNickname

		if peerChanged {
			presence.trackDirectPeer(newNickname)
		}

		output?.sidebarNeedsRefresh()
		output?.updateTitle(for: directConversation)
	}
}
