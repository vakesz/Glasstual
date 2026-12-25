// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

extension ServerSession {
	func receiveWallops(_ message: Message) {
		guard let payload = message.params.first else { return }
		var rewritten = message
		rewritten.rewrite(as: .notice)
		rewritten.params = [
			userNickname,
			String(format: ChatLineFormat.specialNoticeMessage, message.command, payload),
		]
		receivePrivmsgAndNotice(rewritten)
	}

	func receivePrivmsgAndNotice(_ message: Message) {
		guard message.params.count > 1 else { return }
		clearTyping(for: message)
		// An account from old history says nothing about who holds the name now.
		if message.isReplayed == false {
			updateUserIdentity(fromMessageTags: message)
		}
		let result = InboundTextPolicy.classify(command: message.remoteCommand, payload: message.params[1])
		switch result.lineType {
		case .action, .privateMessage, .notice:
			receiveText(message, lineType: result.lineType, text: result.text)
		case .ctcpQuery:
			receiveCTCPQuery(message, text: result.text)
		case .ctcpReply:
			receiveCTCPReply(message, text: result.text)
		default:
			break
		}
	}

	func receiveText(_ message: Message, lineType originalLineType: ChatLineKind, text originalText: String) {
		guard message.params.count > 1 else { return }
		var text = originalText
		if text.isEmpty {
			guard originalLineType == .action || originalLineType == .actionNoHighlight else { return }
			text = " "
		}
		guard !message.params[0].isEmpty else { return }
		let messageTarget = MessageTarget(message.params[0], support: supportInfo)
		let target = messageTarget.name

		if let sender = message.senderNickname, nicknameIsMyself(sender) {
			/* The echo of a message sent without a local print stays unprinted,
			 and one of our own messages to services is shown with its
			 credentials masked, as it was when printed locally. Channel text is
			 never rewritten. */
			if consumeUnprintedEcho(message, target: target, text: text, lineType: originalLineType) {
				return
			}
			if messageTarget.isChannel == false {
				text = WireRedaction.redactedServiceMessage(text, sentTo: target)
			}
		}

		let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		let lineType = InboundTextPolicy.lineType(
			originalLineType, suppressingHighlights: ignore?.ignorePublicMessageHighlights ?? false
		)
		if lineType == .notice, ignore?.ignoreNoticeMessages == true {
			return
		}

		if messageTarget.isChannel {
			guard ignore?.ignorePublicMessages != true else { return }
			receivePublicText(message, lineType: lineType, target: messageTarget, text: text)
		} else if !message.sender.isServer {
			guard ignore?.ignorePrivateMessages != true else { return }
			receivePrivateText(message, lineType: lineType, target: target, text: text)
		} else {
			receiveServerText(message, lineType: lineType, text: text)
		}
	}

	/// A message to `@#channel` reached only some of its members. It is filed in
	/// the channel like any other, and the line keeps the target it went to.
	private func receivePublicText(_ message: Message, lineType: ChatLineKind, target: MessageTarget, text: String) {
		guard let channel = findConversation(target.name) else { return }
		let sender = message.senderNickname ?? ""
		let isSelfMessage = nicknameIsMyself(sender)
		let isNotice = lineType == .notice
		// Capture the read state before asynchronous rendering.
		let alreadySeen = lineArrivedAlreadySeen(message, in: channel)
		let readGeneration = channel.readStateGeneration
		let connectionIdentifier = socket?.uniqueIdentifier
		let completion: PrintedLineCompletion = { [weak self, weak channel] context in
			guard let self, let channel, !isSelfMessage, !alreadySeen, !context.isDuplicate, !isTerminating,
			      socket?.uniqueIdentifier == connectionIdentifier, channel.associatedSession === self,
			      channel.readStateGeneration == readGeneration else { return }
			if isNotice {
				return
			}
			let highlight = context.isHighlight
			if isSafeToPostNotification(for: message, in: channel) {
				notifyEvent(
					highlight ? .highlight : .channelMessage,
					lineType: lineType, target: channel, nickname: sender, text: text,
					messageIdentifier: message.messageIdentifier,
					reachedOnlySome: target.statusPrefix != nil
				)
			}
			if highlight {
				setHighlightState(for: channel)
			}
			setUnreadState(for: channel, isHighlight: highlight)
		}

		if applyMessageRules(to: message, as: .line(lineType), text: text, destination: channel) {
			print(text, by: sender, in: channel, as: lineType, command: message.command,
			      receivedAt: message.receivedAt, isEncrypted: false, referenceMessage: message,
			      statusMessageTarget: target.statusPrefix == nil ? nil : target.wireName, completionBlock: completion)
		}
		/* This weights the speaker. `TranscriptController` weights whoever the rendered
		 line mentioned, which is a different subject; the two do not overlap. */
		guard !isNotice, channel.memberInfo?.findMember(sender) != nil else { return }
		let localNickname = userNickname.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
		channel.recordConversation(
			with: sender,
			direction: text.localizedCaseInsensitiveContains(localNickname) ? .incoming : .mention
		)
	}

	private func receivePrivateText(
		_ message: Message, lineType: ChatLineKind, target: String, text: String
	) {
		let sender = message.senderNickname ?? ""
		let isNotice = lineType == .notice
		let isSelfMessage = nicknameIsMyself(sender)
		/* Usually the direct conversation with the sender, but a ChanServ notice
		 is filed into the channel it names and the notice setting can send any
		 notice to whatever conversation is selected. */
		var destination = findConversation(isSelfMessage ? target : sender)
		var deliveredText = text
		var newPrivateMessage = false
		/* A private message that belongs to a channel (channel-context) is
		 drawn there, beside the command it answers. */
		let peer = isSelfMessage ? target : sender
		let channelContextFiling = channelContextFiling(for: message, peer: peer)
		var channelContext: String?
		var filedInChannel = false

		if case let .channel(channel) = channelContextFiling {
			destination = channel
			channelContext = channel.name
			filedInChannel = true
		} else if isNotice {
			if sender.caseInsensitiveCompare(ServerQuirks.Services.nickServ) == .orderedSame {
				processNickServNotice(text, from: message)
			}
			/* Shown in the selected conversation, a ChanServ notice keeps the
			 `[#channel]` it opens with, which is all that says what it is about. */
			if environment.settings.locationToSendNotices == .selectedConversation {
				destination = output?.selectedConversation(on: self)
			} else if sender.caseInsensitiveCompare(ServerQuirks.Services.chanServ) == .orderedSame,
			          noticeIsFromServices(message)
			{
				(destination, deliveredText) = channelServiceNoticeDestination(current: destination, text: text)
			}
			if destination == nil, environment.settings.locationToSendNotices == .directConversation {
				destination = findConversationOrCreate(isSelfMessage ? target : sender, as: .direct)
			}
		} else if destination == nil {
			newPrivateMessage = true
			destination = findConversationOrCreate(isSelfMessage ? target : sender, as: .direct)
		}
		if case let .query(channelName) = channelContextFiling {
			channelContext = channelName
		}
		if !isSelfMessage {
			xdcc.noteText(text, from: message)
		}
		let textToDeliver = deliveredText
		// Capture the read state before asynchronous rendering.
		let alreadySeen = lineArrivedAlreadySeen(message, in: destination)
		let readGeneration = destination?.readStateGeneration
		let connectionIdentifier = socket?.uniqueIdentifier

		let completion: PrintedLineCompletion = { [weak self, weak destination] context in
			guard let self, let destination, !isSelfMessage, !alreadySeen, !context.isDuplicate, !isTerminating,
			      socket?.uniqueIdentifier == connectionIdentifier, destination.associatedSession === self,
			      destination.readStateGeneration == readGeneration else { return }
			let highlight = context.isHighlight
			if isSafeToPostNotification(for: message, in: destination) {
				let event: UserNotificationEvent = isNotice ? .privateNotice
					: (highlight ? .highlight : (newPrivateMessage ? .newPrivateMessage : .privateMessage))
				notifyEvent(
					event,
					lineType: lineType,
					target: destination,
					nickname: sender,
					text: textToDeliver,
					reachedOnlySome: filedInChannel
				)
			}
			if highlight {
				setHighlightState(for: destination)
			}
			setUnreadState(for: destination, isHighlight: highlight)
		}

		if applyMessageRules(to: message, as: .line(lineType), text: textToDeliver, destination: destination) {
			print(textToDeliver, by: sender, in: destination, as: lineType, command: message.command,
			      receivedAt: message.receivedAt, isEncrypted: false, referenceMessage: message,
			      channelContext: channelContext, privatePeer: isSelfMessage && filedInChannel ? target : nil,
			      completionBlock: completion)
		}
		if !isNotice, !filedInChannel, !isSelfMessage, !message.isReplayed, let destination {
			presence.applyPresence(true, to: destination)
		}
	}

	private func receiveServerText(_ message: Message, lineType: ChatLineKind, text: String) {
		let sender = message.senderNickname ?? ""
		let directConversation = lineType == .notice
			? findConversation(sender)
			: findConversationOrCreate(sender, as: .direct)
		if applyMessageRules(to: message, as: .line(lineType), text: text, destination: directConversation) {
			print(text, by: sender, in: directConversation, as: lineType, command: message.command,
			      receivedAt: message.receivedAt, isEncrypted: false, referenceMessage: message)
		}
		if sender.hasSuffix(ServerQuirks.Proxy.nicknameSuffix),
		   text == ServerQuirks.Proxy.connectedMessage
		{
			addDisconnectCallback { [weak self] in
				self?.printDebugInformation(toConsole: String(localized: .IRC.reconnectingToProxyToRebuildInternal))
				self?.connect(.reconnect)
			}
			disconnect()
		}
	}

	private func channelServiceNoticeDestination(
		current: Conversation?, text: String
	) -> (Conversation?, String) {
		guard let notice = ServiceNoticePolicy.channelNotice(from: text),
		      stringIsChannelName(notice.channelName),
		      let channel = findConversation(notice.channelName)
		else { return (current, text) }
		return (channel, notice.text)
	}
}
