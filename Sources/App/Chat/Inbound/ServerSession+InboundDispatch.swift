// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension ServerSession {
	/** One line from the connection.

	 `Connection` drains the host's callbacks on the main actor in wire order
	 and only for the socket the session still owns, so a line that reaches here
	 belongs to this session and arrives in the order the server sent it. */
	func connectionDidReceive(_ data: String) {
		guard data.isEmpty == false else { return }
		receiveIncomingLine(data)
	}

	/// The five facts the wire parser reads a line against. The one place this
	/// session's state is handed to the parser.
	var messageParsingContext: MessageParsingContext {
		MessageParsingContext(
			serverAddress: serverAddress ?? "",
			maximumNicknameLength: maximumHostmaskNicknameLength(on: self),
			batchEnabled: isCapabilityEnabled(.batch),
			serverTimeEnabled: isCapabilityEnabled(.serverTime),
			isKnownBouncer: znc.isConnected
		)
	}
}

/// `ServerSession.processIncomingMessage` is the overridable seam every inbound
/// message passes through; `dispatchIncomingMessage` is its implementation.
extension ServerSession {
	func dispatchIncomingMessage(_ message: Message) {
		processIncomingMessageAttributes(message)
		if resolveLabeledResponse(for: message) {
			handleZNCStatusNotice(message)
			return
		}
		if consumeReplayedEvent(message) {
			return
		}

		if message.commandNumeric > 0 {
			receiveNumericReply(message)
		} else {
			dispatchRemoteCommand(message)
		}
		handleZNCStatusNotice(message)
	}

	/// The numeric arm of the dispatch above: an error reply, one of the five
	/// groups a known numeric belongs to, or a reply this session only prints.
	func receiveNumericReply(_ message: Message) {
		let rawNumeric = message.commandNumeric
		let numeric = ServerNumeric(rawValue: rawNumeric)
		let shouldPrint = numeric?.requiresSpecialFiltering == true || applyMessageRules(to: message)

		if numeric?.isRateLimitRefusal == true {
			/* A refusal closes no reply of its own, so the requests it answers
			 are closed here before the broad 400–596 error routing sees it. */
			receiveRateLimitRefusalReply(message, shouldPrint: shouldPrint)
			return
		}

		if ServerNumeric.isErrorReply(rawNumeric) {
			receiveErrorNumericReply(message, shouldPrint: shouldPrint)
			return
		}

		if let numeric, let group = numeric.group {
			switch group {
			case .connection:
				handleConnectionNumeric(numeric, message: message, shouldPrint: shouldPrint)
			case .whois:
				handleWhoisNumeric(numeric, message: message, shouldPrint: shouldPrint)
			case .channel:
				handleChannelNumeric(numeric, message: message, shouldPrint: shouldPrint)
			case .presence:
				handlePresenceTrackingNumeric(numeric, message: message, shouldPrint: shouldPrint)
			case .authentication:
				handleAuthenticationTrackingNumeric(numeric, message: message, shouldPrint: shouldPrint)
			case .metadata:
				metadata.receiveNumeric(numeric, message: message)
			}

			return
		}

		guard shouldPrint else { return }
		if whoisReply == .whois, message.params.count > 2 {
			printReply(message, in: output?.selectedConversation(on: self))
		} else {
			printReply(message)
		}
	}
}

private extension ServerSession {
	func receiveIncomingLine(_ data: String) {
		guard isConnected, !isTerminating else { return }
		liveness.lastMessageUptime = ProcessInfo.processInfo.systemUptime
		rawDataLogIncomingTraffic(data)

		/* The line is parsed as it arrived. "Remove formatting" is about what the
		 transcript shows, and it is applied where a line is printed: stripping
		 the raw line took control codes out of channel names, tags and CTCP
		 arguments too, which then named things the server had never sent. */
		guard var message = Message(line: data, context: messageParsingContext) else { return }
		resolveBatch(of: &message)
		guard let interceptedMessage = interceptZNCServerInput(message) else { return }
		message = interceptedMessage
		guard !filterBatchCommandIncomingData(message) else { return }
		processIncomingMessage(message)
	}

	/** The stored server time is the point a bouncer replays from, so it tracks
	 the newest stamp seen, live or replayed. Whether the line itself is replay
	 was decided when it was parsed. */
	func processIncomingMessageAttributes(_ message: Message) {
		let receivedTime = message.receivedAt.timeIntervalSince1970

		guard isLoggedIn, message.hasServerTime, receivedTime > lastMessageServerTime else { return }

		lastMessageServerTime = receivedTime
	}

	func dispatchRemoteCommand(_ message: Message) {
		guard let command = message.remoteCommand else {
			return
		}
		if dispatchCoreRemoteCommand(command, message: message) {
			return
		}
		dispatchExtendedRemoteCommand(command, message: message)
	}

	func dispatchCoreRemoteCommand(_ command: RemoteCommand, message: Message) -> Bool {
		switch command {
		case .notice, .privmsg:
			receivePrivmsgAndNotice(message)
		case .error:
			receiveError(message)
		case .invite:
			receiveInvite(message)
		case .join:
			receiveJoin(message)
		case .kick:
			receiveKick(message)
		case .kill:
			receiveKill(message)
		case .mode:
			receiveMode(message)
		case .nick:
			receiveNick(message)
		case .part:
			receivePart(message)
		case .ping:
			receivePing(message)
		case .quit:
			receiveQuit(message)
		case .topic:
			receiveTopic(message)
		case .wallops:
			receiveWallops(message)
		default:
			return false
		}
		return true
	}

	func dispatchExtendedRemoteCommand(_ command: RemoteCommand, message: Message) {
		switch command {
		case .authenticate, .cap:
			detectZNC(from: message)
			handleCapabilityOrAuthenticationRequest(message)
		case .away:
			receiveAwayNotifyCapability(message)
		case .batch:
			receiveBatch(message)
		case .bouncer:
			receiveBouncer(message)
		case .certinfo:
			receiveCertInfo(message)
		case .chghost:
			receiveChangeHost(message)
		case .account:
			receiveAccountNotify(message)
		case .setname:
			receiveSetName(message)
		case .tagmsg:
			receiveTagMessage(message)
		case .fail, .warn, .note:
			receiveStandardReply(message)
		case .markread:
			readMarkers.receive(message)
		case .redact:
			receiveRedact(message)
		case .rename:
			receiveRename(message)
		case .register, .verify:
			accountRegistration.receive(message)
		case .metadata:
			metadata.receive(message)
		default:
			break
		}
	}
}

extension ServerSession {
	func conversation(forTargetedMessage message: Message) -> Conversation? {
		guard let wireTarget = message.params.first else { return nil }
		let target = MessageTarget(wireTarget, support: supportInfo)
		let name = target.isChannel == false && nicknameIsMyself(target.name) ? message.senderNickname ?? "" : target.name
		guard !name.isEmpty else { return nil }
		return findConversation(name)
	}
}
