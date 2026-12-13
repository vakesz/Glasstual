// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

enum InboundEventPolicy {
	static func cancelsReconnect(forError message: String) -> Bool {
		guard message.hasPrefix(ServerQuirks.LinkClosed.prefix) else { return false }
		return message.hasSuffix(ServerQuirks.LinkClosed.excessFlood)
			|| message.hasSuffix(ServerQuirks.LinkClosed.sendQueueExceeded)
	}

	static func acceptsCertificateChunk(_ data: String) -> Bool {
		(2 ... 65).contains(data.count)
	}

	/// Ceiling on the accumulated ZNC certificate chain. A full chain is a
	/// few kilobytes; without a limit the bouncer can append forever.
	static let maximumCertificateChainLength = 65536
}

private let inboundEventLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "ChannelEvents"
)

extension ServerSession {
	func receiveMode(_ message: Message) {
		guard message.params.count > 1, let channelName = message.params.first else { return }
		let sender = message.senderNickname ?? ""
		let modeString = message.sequence(1)

		guard stringIsChannelName(channelName) else {
			if shouldPrintReceivedCommand("UMODE", withText: modeString, destinedFor: nil, referenceMessage: message) {
				print(
					String(localized: .IRC.setsMode(sender, modeString)),
					by: nil,
					in: nil,
					as: .mode,
					command: message.command,
					receivedAt: message.receivedAt
				)
			}
			return
		}

		guard let channel = findConversation(channelName), channel.isChannel else { return }
		if !message.isPrintOnlyMessage, let modeInfo = channel.modeInfo {
			for mode in modeInfo.updateModes(modeString) where mode.isModeForChangingMemberMode(on: self) {
				guard let symbol = ChannelModeSymbol(mode.modeSymbol) else { continue }
				channel.changeMember(mode.modeParameter ?? "", mode: symbol, value: mode.modeIsSet)
			}
		}

		if shouldPrintReceivedMessage(message, withText: modeString, destinedFor: channel),
		   printsGeneralEvent(isLocalUser: false, in: channel, ignoring: nil)
		{
			print(
				String(localized: .IRC.setsMode(sender, modeString)),
				by: nil,
				in: channel,
				as: .mode,
				command: message.command,
				receivedAt: message.receivedAt
			)
		}
		if !message.isPrintOnlyMessage {
			output?.updateTitle(for: channel)
		}
	}

	func receiveTopic(_ message: Message) {
		guard message.params.count == 2,
		      let channel = findConversation(message.params[0]), channel.isChannel
		else { return }
		let topic = message.params[1]
		if !message.isPrintOnlyMessage {
			channel.topic = topic
		}
		guard shouldPrintReceivedMessage(message, withText: topic, destinedFor: channel) else { return }
		print(
			String(localized: .IRC.changedTheTopic(message.senderNickname ?? "", topic)),
			by: nil,
			in: channel,
			as: .topic,
			command: message.command, receivedAt: message.receivedAt
		)
	}

	func receiveInvite(_ message: Message) {
		guard message.params.count == 2 else { return }
		let sender = message.senderNickname ?? ""
		let invitee = message.params[0]
		let channelName = message.params[1]
		let ignore = message.senderHostmask.flatMap(findAddressBookEntry(forHostmask:))

		guard nicknameIsMyself(invitee) else {
			guard ignore?.ignoreGeneralEventMessages != true else { return }
			/* An invitation addressed to somebody else reaches a client only
			 through `invite-notify`, so one that arrives without it is not an
			 event this session asked to be told about. */
			guard isCapabilityEnabled(.inviteNotify), let channel = findConversation(channelName),
			      shouldPrintReceivedMessage(message, withText: channelName, destinedFor: channel)
			else { return }
			print(
				String(localized: .IRC.invitedToJoin(sender, invitee, channelName)),
				by: nil,
				in: channel,
				as: .invite,
				command: message.command, receivedAt: message.receivedAt
			)
			return
		}

		guard ignore?.ignorePrivateMessages != true else { return }

		let text = String(localized: .IRC.invitedYouToJoin(
			sender,
			message.sender.username ?? "",
			message.sender.address ?? "",
			channelName
		))
		if shouldPrintReceivedMessage(message, withText: channelName, destinedFor: nil) {
			let selectedConversation = output?.selectedConversation(on: self)
			print(text, by: nil, in: selectedConversation, as: .invite, command: message.command,
			      receivedAt: message.receivedAt)
		}
		/* A replayed invitation is a record. Announcing it or joining from it
		 would act on an invitation that may have lapsed long ago. */
		guard message.isReplayed == false else { return }
		notifyEvent(.invite, lineType: .invite, target: nil, nickname: sender, text: channelName)
		// `JOIN 0` is the "leave every channel" form, and the invite target is
		// whatever the inviting user typed, so only real channel names may be
		// auto-joined here.
		if environment.settings.autojoinOnInvite, stringIsChannelName(channelName) {
			joinUnlistedChannel(channelName)
		}
	}

	func receiveError(_ message: Message) {
		let text = message.sequence
		if InboundEventPolicy.cancelsReconnect(forError: text) {
			addDisconnectCallback { [weak self] in self?.cancelReconnect() }
		}
		printError(text, asCommand: message.command)
	}

	func receiveCertInfo(_ message: Message) {
		guard message.params.count == 2,
		      znc.isSendingCertificateInfo,
		      batchMessage(ofKind: .zncTLSInfo, containing: message) != nil,
		      message.sender.isServer,
		      message.senderNickname == ServerQuirks.ZNC.messageSender,
		      InboundEventPolicy.acceptsCertificateChunk(message.sequence),
		      let chainData = znc.certificateChainText,
		      (chainData as NSString).length < InboundEventPolicy.maximumCertificateChainLength
		else { return }
		znc.certificateChainText = chainData + "\(message.sequence)\n"
	}

	/// IRCv3 `chghost`, gated the same way `account-notify` is: a hostmask
	/// rewrite nobody negotiated is not one to believe.
	func receiveChangeHost(_ message: Message) {
		guard isCapabilityEnabled(.changeHost), message.params.count == 2, let nickname = message.senderNickname else { return }
		let username = message.params[0]
		guard username.isHostmaskUsername else {
			inboundEventLogger.error("CHGHOST contains an improperly formatted username")
			return
		}
		let address = message.params[1]
		guard address.isHostmaskAddress else {
			inboundEventLogger.error("CHGHOST contains an improperly formatted address")
			return
		}
		modifyUser(withNickname: nickname) {
			$0.username = username
			$0.address = address
		}
		recordMonitoredActivity(of: nickname, away: nil)
	}
}

/// Where a private message that carries a `channel-context` tag is filed.
enum ChannelContextFiling {
	/// In the channel it names, marked as private.
	case channel(Conversation)
	/// In the query as usual, labelled with the channel it names.
	case query(channelName: String)
}

extension ServerSession {
	/** Where a private message's `channel-context` tag files it, or `nil` when
	 it has none worth reading.

	 The line moves to the channel only when the channel is joined, the other
	 party is in it, the setting allows it, and the line is not a page of the
	 query's own history. Anyone can name a channel, so a sender who is not in
	 it only gets the channel named beside the line in the query. */
	func channelContextFiling(for message: Message, peer: String) -> ChannelContextFiling? {
		guard message.remoteCommand == .privmsg || message.remoteCommand == .notice,
		      let channelName = ChannelContextTag.channelName(in: message.messageTags),
		      stringIsChannelName(channelName)
		else { return nil }

		guard environment.settings.showChannelContextMessagesInChannel,
		      let channel = findConversation(channelName), channel.isChannel, channel.isActive,
		      channel.memberInfo?.findMember(peer) != nil,
		      isQueryHistoryPage(message, peer: peer) == false
		else { return .query(channelName: channelName) }

		return .channel(channel)
	}

	private func isQueryHistoryPage(_ message: Message, peer: String) -> Bool {
		guard let batch = batchMessage(ofKind: .chatHistory, containing: message),
		      let target = batch.batchParameters?.first
		else { return false }
		return stringIsChannelName(target) == false && casefoldNickname(target) == casefoldNickname(peer)
	}
}

extension ServerSession {
	/** IRCv3 `draft/message-redaction`: `REDACT <target> <msgid> [:reason]`.

	 The server relays it to every member who negotiated the capability, the
	 sender included, so the broadcast is also the confirmation of a deletion the
	 reader asked for: nothing is removed locally before it arrives. */
	func receiveRedact(_ message: Message) {
		guard isCapabilityEnabled(.messageRedaction), message.params.count >= 2 else { return }
		let identifier = message.params[1]
		guard identifier.isEmpty == false, let conversation = conversation(forTargetedMessage: message) else { return }

		/* The view owns the stored line while it exists. Without one, the
		 conversation's history is redacted directly. */
		if let presentation = conversation.presentation {
			presentation.noteRedaction(ofMessageIdentifier: identifier)
		} else {
			Scrollback.shared.redactMessage(withIdentifier: identifier, inView: conversation.uniqueIdentifier)
		}

		/* A replayed redaction was logged when it first arrived. */
		guard message.isReplayed == false else { return }
		var event = ChatLine()
		event.receivedAt = message.receivedAt
		event.messageBody = String(localized: .IRC.redactionLogged(message.senderNickname ?? "", identifier))
		conversation.writeToLogFile(event)
	}

	/// A `FAIL REDACT <code> <target> [<msgid>] :<description>`, printed in the
	/// conversation the deletion was asked for.
	func receiveRedactionFailure(_ message: Message) {
		guard message.params.count >= 3 else { return }
		let failure = RedactionFailure(code: message.params[1], description: message.params.last ?? "")
		let conversation = message.params.count > 3 ? findConversation(message.params[2]) : nil
		let text = String(localized: .IRC.redactionFailed(failure.explanation))
		guard shouldPrintReceivedMessage(message, withText: text, destinedFor: conversation) else { return }
		print(text, by: nil, in: conversation, as: .debug, command: message.command, receivedAt: message.receivedAt)
	}
}

extension ServerSession {
	/** Records what `extended-monitor` says about a monitored nickname.

	 With the capability the server sends `AWAY`, `ACCOUNT` and `CHGHOST` for the
	 people on the monitor list even when they share no channel with the
	 session. Such a line proves the person is online, and an `AWAY` also says
	 which way they are leaning, so the address-book tracker follows both. It is
	 the tracker's own state and nothing more: the notification a sign-on raises
	 is the monitor reply's to send, so none is sent from here.

	 Only a nickname the address book is tracking is recorded. The channel-wide
	 handlers have already updated a user the session knows; this is for the
	 monitored person they cannot reach.

	 - Parameter away: `true` or `false` for an `AWAY` line, `nil` for a line
	   that says nothing about presence of that kind. */
	func recordMonitoredActivity(of nickname: String, away: Bool?) {
		guard isCapabilityEnabled(.extendedMonitor), isCapabilityEnabled(.monitorCommand),
		      nicknameIsMyself(nickname) == false,
		      trackedUsers.status(ofUser: nickname) != .unknown
		else {
			return
		}

		if trackedUsers.status(ofUser: nickname) != .available {
			setTrackedNickname(nickname, status: .available, notify: false)
		}

		if let away {
			setTrackedNickname(nickname, status: away ? .away : .notAway, notify: false)
		}
	}
}

/** Why a server refused a `REDACT`, from the code its `FAIL REDACT` carried.

 The codes belong to the draft/message-redaction specification. A code the
 build does not know keeps the server's own description, so a refusal is never
 reported as less than the server said. */
enum RedactionFailure: Equatable, Sendable {
	case forbidden
	case windowExpired
	case unknownMessage
	case invalidTarget
	case other(description: String)

	init(code: String, description: String) {
		self = switch code.uppercased() {
		case "REDACT_FORBIDDEN": .forbidden
		case "REDACT_WINDOW_EXPIRED": .windowExpired
		case "UNKNOWN_MSGID": .unknownMessage
		case "INVALID_TARGET": .invalidTarget
		default: .other(description: description)
		}
	}

	/// The explanation the reader sees, already localized.
	var explanation: String {
		switch self {
		case .forbidden: String(localized: .IRC.redactionForbidden)
		case .windowExpired: String(localized: .IRC.redactionWindowExpired)
		case .unknownMessage: String(localized: .IRC.redactionUnknownMessage)
		case .invalidTarget: String(localized: .IRC.redactionInvalidTarget)
		case let .other(description): description
		}
	}
}
