// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

enum MembershipEventPolicy {
	static func shouldPrint(
		isLocalUser: Bool,
		showJoinLeave: Bool,
		channelDisplay: GeneralEventMessageDisplay,
		addressBookIgnoresEvents: Bool
	) -> Bool {
		isLocalUser || ((showJoinLeave || channelDisplay == .collapse) && channelDisplay != .hide && !addressBookIgnoresEvents)
	}
}

extension ServerSession {
	/// Whether a membership or mode event prints, weighing the three settings
	/// this connection reads it against: the setting, the channel's own
	/// event filter and the address-book entry the sender matched.
	func printsGeneralEvent(
		isLocalUser: Bool,
		in channel: Conversation,
		ignoring entry: AddressBookEntry?
	) -> Bool {
		MembershipEventPolicy.shouldPrint(
			isLocalUser: isLocalUser,
			showJoinLeave: environment.settings.showJoinLeave,
			channelDisplay: channel.config.generalEventMessageDisplay,
			addressBookIgnoresEvents: entry?.ignoreGeneralEventMessages ?? false
		)
	}

	func receiveJoin(_ message: Message) {
		guard let channelName = message.params.first, let sender = message.senderNickname else { return }
		let printOnly = message.isPrintOnlyMessage
		let isLocalUser = nicknameIsMyself(sender)
		let channel: Conversation

		if !printOnly, isLocalUser {
			guard let found = findConversationOrCreate(channelName), !found.isActive, found.isChannel else { return }
			channel = found
			/* The server's clock where it supplies one, so the burst a bouncer
			 replays right after the JOIN is measured against the same clock its
			 lines are stamped with. A JOIN that is itself replayed carries an old
			 stamp, which would close the grace window before the burst behind it
			 arrives; that one is measured from its arrival instead. */
			channel.activate(at: message.isReplayed ? Date() : message.receivedAt)
			identity.hostmask = message.senderHostmask
			output?.sidebarNeedsRefresh()
			requestNamesAfterJoin(of: channel, isReplayed: message.isReplayed)
		} else {
			guard let found = findConversation(channelName), found.isChannel else { return }
			channel = found
		}

		if !printOnly {
			var user = draftUser(withNickname: sender)
			user.nickname = sender
			user.username = message.sender.username
			user.address = message.sender.address
			if isCapabilityEnabled(.extendedJoin), message.params.count >= 3 {
				user.account = IdentityPolicy.account(fromWireValue: message.params[1])
				user.realName = message.params[2]
			}
			channel.memberInfo?.addMember(
				Member(user: addAndReturn(user), prefixes: currentUserPrefixes)
			)
		}

		if !printOnly, !isLocalUser, let directConversation = findConversation(sender), !directConversation.isActive {
			directConversation.activate()
			print(String(localized: .IRC.joinedTheQueryByConnecting(sender)), by: nil, in: directConversation, as: .join,
			      command: message.command, receivedAt: message.receivedAt)
			output?.sidebarNeedsRefresh()
		}

		let ignore = isLocalUser ? nil : message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		if let ignore, !printOnly {
			presence.updateStatus(for: ignore, message: message)
		}
		if applyMessageRules(to: message, text: nil, destination: channel),
		   collapseNetsplitMessage(message, in: channel) == false,
		   printsGeneralEvent(isLocalUser: isLocalUser, in: channel, ignoring: ignore)
		{
			let address = (message.sender.address ?? "").stringByAppendingIRCFormattingStop
			print(
				String(localized: .IRC.joinedTheChannel(sender, message.sender.username ?? "", address)),
				by: nil,
				in: channel, as: .join, command: message.command, receivedAt: message.receivedAt
			)
		}
		guard !printOnly else { return }
		output?.updateTitle(for: channel)
		if isLocalUser, config.sendWhoCommandRequestsToChannels, !isBrokenIRCdKnownAsTwitch {
			requestModes(inChannelNamed: channel.name)
		}
	}

	func receivePart(_ message: Message) {
		guard !(isQuitting && znc.isConnected),
		      let channelName = message.params.first,
		      let channel = findConversation(channelName), channel.isChannel,
		      let sender = message.senderNickname
		else { return }
		let comment = message.params.count > 1 ? message.params[1] : ""
		let isLocalUser = nicknameIsMyself(sender)
		// Read before the sender leaves the member list.
		let membership = ruleMembership(of: sender, in: channel)
		if !message.isPrintOnlyMessage, !message.isReplayed {
			typingTracker.noteTypingState(.done, fromNickname: sender, in: channel)
		}
		if !message.isPrintOnlyMessage {
			if isLocalUser {
				channel.deactivate()
				output?.sidebarNeedsRefresh()
			} else {
				channel.removeMember(withNickname: sender)
			}
		}
		let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		if applyMessageRules(to: message, text: comment, destination: channel, membership: membership),
		   printsGeneralEvent(isLocalUser: isLocalUser, in: channel, ignoring: ignore)
		{
			var text = String(localized: .IRC.leftTheChannel(
				sender,
				message.sender.username ?? "",
				(message.sender.address ?? "").stringByAppendingIRCFormattingStop
			))
			if !comment.isEmpty {
				text = String(localized: .IRC.miscellaneousMessagesRelated(text, comment.stringByAppendingIRCFormattingStop))
			}
			print(text, by: nil, in: channel, as: .part, command: message.command, receivedAt: message.receivedAt)
		}
		if !message.isPrintOnlyMessage {
			output?.updateTitle(for: channel)
		}
	}

	func receiveKick(_ message: Message) {
		guard message.params.count > 1,
		      let channel = findConversation(message.params[0]), channel.isChannel,
		      let sender = message.senderNickname
		else { return }
		let target = message.params[1]
		let comment = message.params.count > 2 ? message.params[2] : ""
		let isLocalUser = nicknameIsMyself(target)
		// Read before a kick of the local user empties the member list.
		let membership = ruleMembership(of: sender, in: channel)
		if !message.isPrintOnlyMessage, !message.isReplayed {
			typingTracker.noteTypingState(.done, fromNickname: target, in: channel)
		}
		if !message.isPrintOnlyMessage {
			if isLocalUser {
				channel.deactivate()
				output?.sidebarNeedsRefresh()
				notifyEvent(.kick, lineType: .kick, target: channel, nickname: sender, text: comment)
				if environment.settings.rejoinOnKick, !channel.errorOnLastJoinAttempt {
					printDebugInformation(String(localized: .IRC.attemptingToRejoinChannelInThree), in: channel)
					let key = channel.uniqueIdentifier
					scheduled.rejoins[key]?.stop()
					scheduled.rejoins[key] = SessionTimer.once(after: 3) { [weak self, weak channel] in
						guard let self, let channel else { return }

						scheduled.rejoins[key] = nil
						join(channel)
					}
				}
			} else {
				channel.removeMember(withNickname: target)
			}
		}
		let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		if applyMessageRules(to: message, text: comment, destination: channel, membership: membership),
		   printsGeneralEvent(isLocalUser: isLocalUser, in: channel, ignoring: ignore)
		{
			let text = String(localized: .IRC.kickedFromTheChannel(sender, target, comment.stringByAppendingIRCFormattingStop))
			print(text, by: nil, in: channel, as: .kick, command: message.command, receivedAt: message.receivedAt)
		}
		if !message.isPrintOnlyMessage {
			output?.updateTitle(for: channel)
		}
	}

	func receiveQuit(_ message: Message) {
		guard let sender = message.senderNickname,
		      !message.isPrintOnlyMessage || !message.params.isEmpty else { return }
		let printOnly = message.isPrintOnlyMessage
		if !printOnly, !message.isReplayed {
			typingTracker.removeNickname(sender)
		}
		let layout = PrintOnlyLayout(message)
		let conversationName = layout.conversationName
		let comment = layout.payload ?? ""
		let isLocalUser = nicknameIsMyself(sender)
		if !isLocalUser {
			xdcc.noteQuit(of: sender, message: message)
		}
		let user = printOnly ? nil : findUser(sender)
		if !printOnly, user == nil {
			return
		}
		let ignore = isLocalUser ? nil : message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		if let ignore, !printOnly {
			presence.updateStatus(for: ignore, message: message)
		}

		var quitText = String(localized: .IRC.leftIrc(
			sender,
			message.sender.username ?? "",
			(message.sender.address ?? "").stringByAppendingIRCFormattingStop
		))
		if !comment.isEmpty {
			quitText = String(localized: .IRC.miscellaneousMessagesRelatedToIrcEvents(quitText, comment.stringByAppendingIRCFormattingStop))
		}

		var actedRules: Set<String> = []
		func process(_ conversation: Conversation) {
			// Read before the sender leaves the member list.
			let membership = ruleMembership(of: sender, in: conversation)
			if !isLocalUser, !printOnly, let user {
				if conversation.isChannel {
					guard let member = userAssociated(user, with: conversation) else { return }
					conversation.memberInfo?.removeMember(member)
				} else if conversation.isDirect, casefoldNickname(sender) == casefoldNickname(conversation.name) {
					presence.applyPresence(false, to: conversation)
				} else {
					return
				}
			}
			let text = conversation.isChannel ? quitText : String(localized: .IRC.leftTheQueryByDisconnecting(sender))
			if conversation.isChannel {
				let canPrint = applyMessageRules(
					to: message,
					text: comment,
					destination: conversation,
					membership: membership,
					actedRules: &actedRules
				) && collapseNetsplitMessage(message, in: conversation) == false
					&& printsGeneralEvent(isLocalUser: isLocalUser, in: conversation, ignoring: ignore)
				output?.updateTitle(for: conversation)
				guard canPrint else { return }
			}
			print(text, by: nil, in: conversation, as: .quit, command: message.command, receivedAt: message.receivedAt)
		}

		if printOnly {
			guard let conversationName, let conversation = findConversation(conversationName) else { return }
			process(conversation)
		} else if isLocalUser {
			/* The local user's own quit is printed everywhere, related or not. */
			conversationList.forEach(process)
		} else if let user {
			/* Only the channels the person is in and their query have anything
			 to show or change; every other conversation returned without
			 printing. */
			relatedChannels(of: user).forEach(process)
			if let direct = directConversation(named: sender) {
				process(direct)
			}
			/* They can come back while the directory still holds them, and what
			 they said about being away ended with this connection. */
			if user.isAway {
				modifyUser(withNickname: sender, asAway: false)
			}
			output?.updateTitle(for: self)
		}
	}

	func receiveKill(_ message: Message) {
		guard let nickname = message.params.first else { return }
		if !message.isPrintOnlyMessage, !message.isReplayed {
			typingTracker.removeNickname(nickname)
		}
		guard let user = findUser(nickname) else { return }
		for channel in relatedChannels(of: user, ordered: false) {
			channel.removeMember(withNickname: nickname)
		}
	}

	/// The query with `nickname`, if one is open. A channel never matches: its
	/// name cannot be a nickname.
	func directConversation(named nickname: String) -> Conversation? {
		guard let conversation = findConversation(nickname), conversation.isDirect else { return nil }
		return conversation
	}

	/** Asks for the member list a server withholds from a joining client.

	 With `draft/no-implicit-names` the server no longer follows a JOIN with 353
	 and 366, so the list is requested here. The reply is read as the initial
	 one because the channel has not yet received names, which is the same test
	 that tells the first reply from the answer to a later `/names`. A JOIN
	 replayed from history says nothing about the channel being joined now. */
	private func requestNamesAfterJoin(of channel: Conversation, isReplayed: Bool) {
		guard isReplayed == false, isCapabilityEnabled(.noImplicitNames), channel.channelNamesReceived == false else {
			return
		}

		send(.names, arguments: [channel.name])
	}
}
