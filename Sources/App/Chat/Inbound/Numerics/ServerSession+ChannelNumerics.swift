// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession {
	func handleChannelNumeric(_ numeric: ServerNumeric, message: Message, shouldPrint: Bool) {
		switch numeric {
		case .channelmodeis: handleChannelModeNumeric(message)
		case .topic: handleTopicNumeric(message)
		case .topicwhotime: handleTopicMetadataNumeric(message)
		case .creationtime: break
		case .inviting: handleInvitingNumeric(message, shouldPrint: shouldPrint)
		case .ison: handleISONNumeric(message, shouldPrint: shouldPrint)
		case .whoreply: handleWHONumeric(message, shouldPrint: shouldPrint)
		case .whospcrpl: handleWHOXNumeric(message, shouldPrint: shouldPrint)
		case .endofwho:
			let requestWasHidden = requestedCommands.recordWhoRequestClosed(for: supportInfo.casefoldString(message.param(at: 1)))
			if requestWasHidden == false, shouldPrint {
				printReplyToHiddenCommandResponsesConsole(message)
			}
		case .namereply: handleNamesNumeric(message, shouldPrint: shouldPrint)
		case .endofnames: handleEndOfNamesNumeric(message, shouldPrint: shouldPrint)
		case .liststart: channelListPresentation?.channelListDidStart(for: self)
		case .list: handleListNumeric(message)
		case .listend: channelListPresentation?.channelListDidFinish(for: self)
		case .banlist, .invitelist, .exceptlist, .quietlist:
			handleModeListNumeric(numeric, message: message, shouldPrint: shouldPrint)
		case .endofbanlist, .endofinvitelist, .endofexceptlist, .endofquietlist:
			handleEndOfModeListNumeric(numeric, message: message, shouldPrint: shouldPrint)
		default: break
		}
	}

	private func handleChannelModeNumeric(_ message: Message) {
		guard message.params.count > 2 else { return }
		let modeString = message.sequence(2)
		guard modeString != "+", let channel = findConversation(message.params[1]) else { return }
		if channel.isActive {
			channel.modeInfo?.clear()
			_ = channel.modeInfo?.updateModes(modeString)
		}
		let shouldPrint = applyMessageRules(to: message, text: modeString, destination: channel)
		channel.channelModesReceived = true
		if shouldPrint {
			print(
				String(localized: .IRC.miscellaneousMessagesRelatedMode(channel.modeInfo?.stringWithMaskedPassword ?? modeString)),
				by: nil,
				in: channel, as: .mode, command: message.command, receivedAt: message.receivedAt
			)
		}
	}

	private func handleTopicNumeric(_ message: Message) {
		guard message.params.count == 3, let channel = findConversation(message.params[1]) else { return }
		let topic = message.params[2]
		let shouldPrint = applyMessageRules(to: message, text: topic, destination: channel)
		channel.topic = topic
		if shouldPrint {
			print(String(localized: .IRC.miscellaneousMessagesRelatedTopic(topic)), by: nil, in: channel, as: .topic,
			      command: message.command, receivedAt: message.receivedAt)
		}
	}

	private func handleTopicMetadataNumeric(_ message: Message) {
		guard message.params.count == 4, let channel = findConversation(message.params[1]),
		      applyMessageRules(to: message, text: nil, destination: channel)
		else { return }
		let setter = message.params[2].nicknameFromHostmask
		/* An unreadable timestamp leaves the date out rather than claiming the
		 topic was set in 1970. */
		let date = ircWireTimestampDate(from: message.params[3])
		print(
			String(localized: .IRC.miscellaneousMessagesRelatedSet(
				setter,
				date.flatMap { DateFormatting.formatted($0, dateStyle: .long, timeStyle: .long, relative: true) } ?? ""
			)),
			by: nil,
			in: channel,
			as: .topic, command: message.command, receivedAt: message.receivedAt
		)
	}

	private func handleInvitingNumeric(_ message: Message, shouldPrint: Bool) {
		guard shouldPrint, message.params.count == 3, let channel = findConversation(message.params[2]) else { return }
		print(
			String(localized: .IRC.invitingToJoin(message.params[1], channel.name)),
			by: nil,
			in: channel,
			as: .debug,
			command: message.command, receivedAt: message.receivedAt
		)
	}

	/** Reconciles presence with one `RPL_ISON`.

	 The reply names who is online among the nicknames its own command asked
	 about, and says nothing about anyone else: a poll longer than one command
	 draws one reply per command. Only those nicknames are reconciled. */
	private func handleISONNumeric(_ message: Message, shouldPrint: Bool) {
		let visible = requestedCommands.visibleIsonRequest
		let asked = Set(requestedCommands.recordIsonRequestClosed().map(casefoldNickname))
		if visible {
			if shouldPrint {
				printReplyToHiddenCommandResponsesConsole(message)
			}
			return
		}
		let online = LineParser.wireTokens(in: message.sequence)
		let tracked = supportsAdvancedTracking ? [:] : trackedUsers.trackedUsers
		let foldedOnline = Set(online.map(casefoldNickname))
		for (nickname, previousValue) in tracked where asked.contains(casefoldNickname(nickname)) {
			let isOnline = foldedOnline.contains(casefoldNickname(nickname))
			let status: AddressBookUserTrackingStatus = if previousValue, !isOnline,
			                                               !presencePolling.isFirstISONReply
			{
				.signedOff
			} else if !previousValue, isOnline {
				presencePolling.isFirstISONReply ? .available : .signedOn
			} else {
				.unknown
			}
			if status != .unknown {
				setTrackedNickname(nickname, status: status, notify: true)
			}
		}
		/* The first poll is every command it sent, not just the first reply. */
		if requestedCommands.hasOpenIsonRequest == false {
			presencePolling.isFirstISONReply = false
		}
		for directConversation in conversationList where directConversation.isDirect {
			let foldedName = casefoldNickname(directConversation.name)
			guard asked.contains(foldedName) else { continue }
			applyPresence(foldedOnline.contains(foldedName), to: directConversation)
		}
	}

	private func handleWHONumeric(_ message: Message, shouldPrint: Bool) {
		guard message.params.count >= 8 else { return }
		if requestedCommands.visibleWhoRequest(for: supportInfo.casefoldString(message.params[1])) {
			if shouldPrint {
				printReplyToHiddenCommandResponsesConsole(message)
			}
			return
		}
		guard let channel = findConversation(message.params[1]) else { return }
		let rawRealName = message.params[7]
		let realName = rawRealName.firstIndex(of: " ").map { String(rawRealName[rawRealName.index(after: $0)...]) }
			?? rawRealName
		receiveWhoReply(in: channel, reply: WHOReply(
			nickname: message.params[5], username: message.params[2], address: message.params[3],
			flags: message.params[6], realName: realName, account: nil, updatesAccount: false
		))
	}

	private func handleWHOXNumeric(_ message: Message, shouldPrint: Bool) {
		guard message.params.count >= 9 else { return }
		guard message.params[1] == ServerQuirks.whoxToken,
		      !requestedCommands.visibleWhoRequest(for: supportInfo.casefoldString(message.params[2]))
		else {
			if shouldPrint {
				printReplyToHiddenCommandResponsesConsole(message)
			}
			return
		}
		guard let channel = findConversation(message.params[2]) else { return }
		receiveWhoReply(in: channel, reply: WHOReply(
			nickname: message.params[5], username: message.params[3], address: message.params[4],
			flags: message.params[6], realName: message.params[8],
			account: IdentityPolicy.account(fromWireValue: message.params[7]),
			updatesAccount: true
		))
	}

	private func handleNamesNumeric(_ message: Message, shouldPrint: Bool) {
		guard message.params.count > 3 else { return }
		if shouldPrint {
			printReplyToHiddenCommandResponsesConsole(message)
		}
		guard let channel = findConversation(message.params[2]), !channel.channelNamesReceived else { return }
		channel.withMemberPresentationUpdates {
			for rawName in LineParser.wireTokens(in: message.params[3]) {
				addName(rawName, to: channel)
			}
		}
	}

	private func addName(_ rawName: String, to channel: Conversation) {
		var modes: [ChannelModeSymbol] = []
		var nameStart = rawName.startIndex
		while nameStart < rawName.endIndex,
		      let mode = supportInfo.modeSymbol(forUserPrefix: String(rawName[nameStart]))
		{
			modes.append(mode)
			nameStart = rawName.index(after: nameStart)
		}
		/* The prefixes arrive in the server's rank order, so the set built from
		 them is already ordered. */
		let hostmask = String(rawName[nameStart...])

		/* A token that is nothing but prefix characters names nobody. Taking it
		 anyway added a member and a directory user under the empty nickname,
		 which every later lookup then matched by accident. */
		guard hostmask.isEmpty == false else { return }

		let parsed = hostmask.hostmask(on: self)
		let nickname = parsed?.nickname ?? hostmask
		let user: User
		if let existing = findUser(nickname) {
			user = existing
		} else {
			var newUser = User(nickname: nickname)
			newUser.username = parsed?.username
			newUser.address = parsed?.address
			user = addAndReturn(newUser)
		}
		/* The NAMES reply is the server's own list, so its prefixes are the
		 truth about every name in it — including one the session already holds a
		 member for. Keeping the member and dropping its prefixes left an
		 operator unmarked whenever the reply arrived after the JOIN did. */
		var editedMember = userAssociated(user, with: channel)
			?? Member(user: user, prefixes: currentUserPrefixes)
		editedMember.prefixes = currentUserPrefixes
		editedMember.modes = ChannelModeSymbolSet(modes)
		channel.memberInfo?.addMember(editedMember)
	}

	private func handleEndOfNamesNumeric(_ message: Message, shouldPrint: Bool) {
		guard message.params.count == 3 else { return }
		if shouldPrint {
			printReplyToHiddenCommandResponsesConsole(message)
		}
		guard let channel = findConversation(message.params[1]), !channel.channelNamesReceived else { return }
		channel.channelNamesReceived = true
		sendInitialWhoRequest(to: channel)
		if channel.numberOfMembers == 1, !isBrokenIRCdKnownAsTwitch {
			if let defaultModes = channel.config.defaultModes, !defaultModes.isEmpty {
				sendModes(defaultModes, withParametersString: nil, inChannelNamed: channel.name)
			}
			if let defaultTopic = channel.config.defaultTopic, !defaultTopic.isEmpty {
				sendTopic(to: defaultTopic, in: channel)
			}
		}
		output?.updateTitle(for: channel)
	}

	private func handleListNumeric(_ message: Message) {
		guard message.params.count > 2, message.params[1] != "*" else { return }
		channelListPresentation?.channelListDidReceive(
			channelNamed: message.params[1],
			memberCount: UInt(message.params[2]) ?? 0,
			topic: message.sequence(3),
			for: self
		)
	}

	private func handleModeListNumeric(_ numeric: ServerNumeric, message: Message, shouldPrint: Bool) {
		guard message.params.count > 2, let maskKind = ChannelMaskKind(numeric: numeric) else { return }
		/* RPL_QUIETLIST (728) writes the mode letter between the channel and the
		 mask, and nothing else does. The letter itself is what says the field is
		 there: counting parameters misreads a 728 that omits the setter and
		 timestamp, and one that carries an extra field. */
		let hasModeLetterField = numeric == .quietlist &&
			message.params.count > 3 && message.params[2].isModeSymbol
		let offset = hasModeLetterField ? 1 : 0
		let mask = message.params[2 + offset]
		let extended = message.params.count > 4 + offset
		let author = extended ? message.params[3 + offset].nicknameFromHostmask : nil
		/* An unreadable timestamp drops the "set by" clause rather than dating
		 the entry to 1970. */
		let date = extended ? ircWireTimestampDate(from: message.params[4 + offset]) : nil
		let channelName = message.params[1]
		let took = sessionWindows?.maskListEntryReceived(
			for: self,
			inChannelNamed: channelName,
			modeSymbol: hasModeLetterField ? message.params[2] : maskListModeSymbol(for: maskKind),
			mask: mask,
			setBy: author,
			creationDate: date
		)
		if took == true {
			return
		}
		guard shouldPrint else { return }
		let text = maskKind.entryText(
			channelName: channelName,
			mask: mask,
			setBy: author,
			date: date.flatMap { DateFormatting.formatted($0, dateStyle: .long, timeStyle: .long, relative: true) }
		)
		print(text, by: nil, in: nil, as: .debug, command: message.command, receivedAt: message.receivedAt)
	}

	private func handleEndOfModeListNumeric(_ numeric: ServerNumeric, message: Message, shouldPrint: Bool) {
		guard let maskKind = ChannelMaskKind(numeric: numeric) else { return }
		/* RPL_ENDOFQUIETLIST writes the mode letter between the channel and the
		 explanatory text, the way its RPL_QUIETLIST siblings do. */
		let hasModeLetterField = numeric == .endofquietlist &&
			message.params.count > 3 && message.params[2].isModeSymbol
		let took = message.params.count > 1
			? sessionWindows?.maskListFinished(
				for: self,
				inChannelNamed: message.params[1],
				modeSymbol: hasModeLetterField ? message.params[2] : maskListModeSymbol(for: maskKind)
			)
			: nil
		if took != true, shouldPrint {
			printReply(message)
		}
	}

	/** The mode letter a list is kept under.

	 Only the quiet numerics write the letter on the wire; for the rest it is
	 what ISUPPORT says, which is also what the window showing the list asked
	 for. `EXCEPTS` and `INVEX` may name a letter other than `e` and `I`, so the
	 letter is read from the same place the window read it rather than assumed.
	 An unadvertised list has no letter, and an entry for one belongs to no
	 window. */
	private func maskListModeSymbol(for maskKind: ChannelMaskKind) -> String {
		supportInfo.modeSymbol(forList: maskKind.supportListKind)?.description ?? ""
	}
}
