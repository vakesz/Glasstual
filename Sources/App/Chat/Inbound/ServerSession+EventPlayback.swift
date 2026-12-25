// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/** What an event line says and what identifies it, for an event that arrives now
 and for the same event history repeats. */
struct EventLine {
	let text: String
	let kind: ChatLineKind
	/// See ``ChatLine/eventSubject``.
	let subject: String

	static func join(_ message: Message, by sender: String) -> Self {
		Self(
			text: String(localized: .IRC.joinedTheChannel(
				sender, message.sender.username ?? "", address(of: message)
			)),
			kind: .join, subject: sender
		)
	}

	static func part(_ message: Message, by sender: String, comment: String) -> Self {
		var text = String(localized: .IRC.leftTheChannel(sender, message.sender.username ?? "", address(of: message)))
		if !comment.isEmpty {
			text = String(localized: .IRC.miscellaneousMessagesRelated(text, comment.stringByAppendingIRCFormattingStop))
		}
		return Self(text: text, kind: .part, subject: sender)
	}

	static func kick(of target: String, by sender: String, comment: String) -> Self {
		Self(
			text: String(localized: .IRC.kickedFromTheChannel(sender, target, comment.stringByAppendingIRCFormattingStop)),
			kind: .kick, subject: target
		)
	}

	/// `inQuery` is the shorter form a direct conversation shows.
	static func quit(_ message: Message, by sender: String, comment: String, inQuery: Bool) -> Self {
		if inQuery {
			return Self(text: String(localized: .IRC.leftTheQueryByDisconnecting(sender)), kind: .quit, subject: sender)
		}
		var text = String(localized: .IRC.leftIrc(sender, message.sender.username ?? "", address(of: message)))
		if !comment.isEmpty {
			text = String(localized: .IRC.miscellaneousMessagesRelatedToIrcEvents(
				text, comment.stringByAppendingIRCFormattingStop
			))
		}
		return Self(text: text, kind: .quit, subject: sender)
	}

	/// `isLocalUser` is for a change that happens now: whose nickname an old
	/// one was is not something this session can tell.
	static func nick(from oldNickname: String, to newNickname: String, isLocalUser: Bool) -> Self {
		Self(
			text: isLocalUser
				? String(localized: .IRC.youreNowKnown(newNickname))
				: String(localized: .IRC.isNowKnown(oldNickname, newNickname)),
			kind: .nick, subject: oldNickname
		)
	}

	static func mode(_ modeString: String, by sender: String) -> Self {
		Self(text: String(localized: .IRC.setsMode(sender, modeString)), kind: .mode, subject: "\(sender) \(modeString)")
	}

	static func topic(_ topic: String, by sender: String) -> Self {
		Self(text: String(localized: .IRC.changedTheTopic(sender, topic)), kind: .topic, subject: "\(sender) \(topic)")
	}

	private static func address(of message: Message) -> String {
		(message.sender.address ?? "").stringByAppendingIRCFormattingStop
	}
}

/** Events inside a batch of history: `draft/event-playback`, and whatever else a
 server or bouncer puts there.

 They are a record. The people who joined then are not here now, and a mode or
 a topic from then is not the current one, so such an event becomes a line in
 the conversation and nothing else. Every message of a replay batch passes
 ``consumeReplayedEvent(_:)`` before any handler that keeps state sees it. */
extension ServerSession {
	func print(_ event: EventLine, in conversation: Conversation, for message: Message) {
		print(
			event.text, by: nil, in: conversation, as: event.kind, command: message.command,
			receivedAt: message.receivedAt, referenceMessage: message, eventSubject: event.subject
		)
	}

	/** Deals with `message` if it is one history repeats and no handler may act
	 on it, and reports whether it did.

	 What passes are the messages whose handlers know a replay: what people
	 wrote, reactions, deletions, invitations and standard replies. So does what
	 ZNC's buffextras module was rewritten into, which is only printed already.
	 The events a conversation shows are printed here. Anything else a server
	 may add, such as an away notice, would only change what is known now, and is
	 dropped. */
	func consumeReplayedEvent(_ message: Message) -> Bool {
		guard message.isPrintOnlyMessage == false, let batch = message.parentBatchMessage?.replayBatch else { return false }
		switch message.remoteCommand {
		case .privmsg, .notice, .tagmsg, .redact, .invite, .fail, .warn, .note, .batch:
			return false
		default:
			if message.remoteCommand?.isConversationEvent == true {
				printReplayedEvent(message, from: batch)
			}
			return true
		}
	}

	private func printReplayedEvent(_ message: Message, from batch: MessageBatch) {
		guard let conversation = conversation(ofReplayedEvent: message, in: batch),
		      let event = replayedEventLine(message, in: conversation),
		      historyHolds(event, of: message, in: conversation) == false,
		      messageRulesHide(message, text: replayedRuleText(of: message), destination: conversation) == false,
		      conversation.isDirect || event.kind == .topic || printsReplayedEvent(message, in: conversation)
		else { return }
		print(event, in: conversation, for: message)
	}

	/** The conversation whose history the event is part of.

	 The batch names it. A QUIT or NICK does not, so where the batch leaves it
	 out they have no place. */
	private func conversation(ofReplayedEvent message: Message, in batch: MessageBatch) -> Conversation? {
		if let target = batch.batchParameters?.first, target.isEmpty == false {
			return findConversation(target)
		}
		switch message.remoteCommand {
		case .quit, .nick: return nil
		default: return message.params.first.flatMap { findConversation($0) }
		}
	}

	/// What the event reads as, or `nil` where it says too little or has no
	/// place in this kind of conversation.
	private func replayedEventLine(_ message: Message, in conversation: Conversation) -> EventLine? {
		let sender = message.senderNickname ?? ""
		let params = message.params
		guard sender.isEmpty == false, conversation.isChannel || conversation.isDirect else { return nil }
		switch message.remoteCommand {
		case .quit:
			return .quit(message, by: sender, comment: params.first ?? "", inQuery: conversation.isDirect)
		case .nick:
			guard let newNickname = params.first, newNickname.isEmpty == false, newNickname != sender else { return nil }
			return .nick(from: sender, to: newNickname, isLocalUser: false)
		case .join where conversation.isChannel && params.isEmpty == false:
			return .join(message, by: sender)
		case .part where conversation.isChannel && params.isEmpty == false:
			return .part(message, by: sender, comment: params.dropFirst().first ?? "")
		case .kick where conversation.isChannel && params.count > 1:
			return .kick(of: params[1], by: sender, comment: params.dropFirst(2).first ?? "")
		case .mode where conversation.isChannel && params.count > 1:
			return .mode(message.sequence(1), by: sender)
		case .topic where conversation.isChannel && params.count == 2:
			return .topic(params[1], by: sender)
		default:
			return nil
		}
	}

	/// Whether the event is stored already: under its identifier, or by its
	/// time, its kind and its subject. The second is asked even of an event with
	/// an identifier, because some servers leave it off the QUIT they send the
	/// person who quits and add it when history repeats it.
	private func historyHolds(_ event: EventLine, of message: Message, in conversation: Conversation) -> Bool {
		let duplicates = environment.services.scrollback.duplicates
		if let identifier = message.messageIdentifier, identifier.isEmpty == false,
		   duplicates.containsMessageIdentifier(identifier, forView: conversation.uniqueIdentifier)
		{
			return true
		}
		return duplicates.containsEvent(
			event.kind, about: event.subject, at: message.receivedAt, forView: conversation.uniqueIdentifier
		)
	}

	/// The settings that hide the event when it happens hide it here too.
	private func printsReplayedEvent(_ message: Message, in channel: Conversation) -> Bool {
		if message.remoteCommand == .mode {
			return printsGeneralEvent(isLocalUser: false, in: channel, ignoring: nil)
		}
		let subject = message.remoteCommand == .kick ? message.param(at: 1) : message.senderNickname ?? ""
		return printsGeneralEvent(
			isLocalUser: nicknameIsMyself(subject), in: channel,
			ignoring: message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))
		)
	}

	/// The part of the event a message rule reads, as it does when it happens.
	private func replayedRuleText(of message: Message) -> String? {
		switch message.remoteCommand {
		case .join: nil
		case .mode: message.sequence(1)
		case .part, .topic: message.param(at: 1)
		case .kick: message.param(at: 2)
		default: message.param(at: 0)
		}
	}
}
