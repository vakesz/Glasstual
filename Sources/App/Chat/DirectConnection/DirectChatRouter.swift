// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

struct DirectChatOffer: Equatable {
	let address: String
	let port: UInt16
	let token: String?
	/// Offered as `DCC SCHAT`, asking for the chat to run over TLS.
	let isSecure: Bool

	init(address: String, port: UInt16, token: String?, isSecure: Bool = false) {
		self.address = address
		self.port = port
		self.token = token
		self.isSecure = isSecure
	}

	var isPassive: Bool {
		port == 0
	}
}

enum DirectChatPolicy {
	static func parseOffer(_ source: String) -> DirectChatOffer? {
		var input = CommandTokenizer(source)
		/* A DCC CHAT offer names the DCC subcommand and then the chat protocol,
		 both spelled "CHAT". The two reads look identical because the tokens
		 are. A secure offer spells the subcommand "SCHAT" and keeps the
		 protocol "CHAT". */
		let dccSubcommand = input.nextUppercaseToken()
		let chatProtocol = input.nextUppercaseToken()
		let isSecure = dccSubcommand == DCCCommand.secureChat.rawValue
		guard dccSubcommand == DCCCommand.chat.rawValue || isSecure, chatProtocol == "CHAT" else { return nil }
		let address = DCCWireFormat.displayAddress(input.nextToken())
		let portText = input.nextToken()
		let rawToken = input.nextToken()
		let tokenText = rawToken.hasPrefix("T") ? String(rawToken.dropFirst()) : rawToken
		let token = tokenText.isEmpty ? nil : tokenText
		guard portText.allSatisfy(\.isASCIIDigit), let portValue = Int(portText),
		      portValue >= 0, portValue <= 65535,
		      /* A passive offer names a token and an active one does not. An
		      	active one that does answers a passive offer, and this client
		      	never makes one of those for a chat. */
		      (portValue == 0) == (token != nil),
		      token?.allSatisfy(\.isASCIIDigit) ?? true
		else { return nil }
		if portValue > 0, !address.isIPAddress {
			return nil
		}
		return DirectChatOffer(address: address, port: UInt16(portValue), token: token, isSecure: isSecure)
	}

	/** Whether the session is willing to dial the address the offer names.

	 An active offer decides which host this session connects to, exactly as a
	 DCC SEND offer does, so it goes through the same refusal: loopback, the
	 documentation ranges and, unless the user allows it, a private network are
	 not addresses a peer gets to point us at. A passive offer names none, since
	 the peer connects to us, so there is nothing to refuse. */
	static func isDialable(_ offer: DirectChatOffer, allowingPrivateNetworks: Bool) -> Bool {
		offer.isPassive || DCCWireFormat.accepts(offer.address, allowingPrivateNetworks: allowingPrivateNetworks)
	}

	static func listeningArguments(address: String, port: UInt16, token: String?) -> String {
		let base = "chat \(address) \(port)"
		return token.map { "\(base) \($0)" } ?? base
	}

	static func conversationName(for nickname: String) -> String {
		"=\(nickname)"
	}

	/// The alert a chat offer is put to the user with. The address is what the
	/// user is actually being asked to approve: the nickname alone says nothing
	/// about where the connection would go.
	static func offerRequest(_ offer: DirectChatOffer, from sender: String, id: String) -> AlertRequest {
		let body = switch (offer.isPassive, offer.isSecure) {
		case (true, false): PromptStrings.DirectChat.body(sender: sender)
		case (true, true): PromptStrings.DirectChat.secureBody(sender: sender)
		case (false, false): ConnectionSafetyStrings.DirectChat.requestBody(sender: sender, address: offer.address)
		case (false, true): ConnectionSafetyStrings.DirectChat.secureRequestBody(sender: sender, address: offer.address)
		}
		return AlertRequest(
			title: offer.isSecure
				? PromptStrings.DirectChat.secureTitle(sender: sender)
				: PromptStrings.DirectChat.title(sender: sender),
			body: body,
			defaultButton: PromptStrings.Action.accept,
			alternateButton: PromptStrings.Action.decline,
			sensitivity: .security,
			keywords: [.default: .accept, .alternate: .decline],
			reference: id,
			accessibilityIdentifier: AccessibilityIdentifier.dccChatOffer
		)
	}

	/// Why a direct chat ended. A chat the peer closed, and a failure there is
	/// nothing to do about, read as closed.
	static func closedNotice(peer: String, error: DCCTransferError?) -> String {
		guard let error else {
			return String(localized: .IRC.directChatDccChatWithClosed(peer))
		}
		if let message = ConnectionSafetyStrings.SecureDCC.message(for: error, peer: peer) {
			return message
		}

		let resource: LocalizedStringResource = switch error {
		case .connectTimeout:
			.IRC.directChatFailedNoAnswer(peer)
		case .noOpenPort:
			.IRC.directChatFailedNoPort(peer)
		case let .interfaceUnavailable(interface):
			.IRC.directChatFailedInterface(peer, interface)
		case let .network(description):
			.IRC.directChatWithClosed(peer, description)
		case .stalled, .closedByPeer, .badParameter, .rejectedPeerAddress, .oversizedTransfer, .fileUnreadable,
		     .fileUnwritable, .storageFull, .peerCertificateRejected, .peerCertificateRequired,
		     .weakPeerCertificate, .tlsHandshakeFailed, .identityUnavailable:
			.IRC.directChatDccChatWithClosed(peer)
		}
		return String(localized: resource)
	}

	static func establishedNotice(peer nickname: String, secureSession: DCCSecureSessionInfo?) -> String {
		guard let secureSession else {
			return String(localized: .IRC.directChatWithEstablished(nickname))
		}
		return secureSession.peer == nil
			? String(localized: .IRC.secureDirectChatEstablishedUnverified(nickname, secureSession.protocolName))
			: String(localized: .IRC.secureDirectChatEstablishedVerified(nickname, secureSession.protocolName))
	}
}

/** The direct chats of one session: the offers that open them, the
 conversations they are held in and what is said there.

 A chat has a connection of its own, so it goes on when the session's ends. */
final class DirectChatRouter {
	private weak var host: (any DirectChatHost)?
	private let questions: DCCQuestions

	init(host: any DirectChatHost, questions: DCCQuestions) {
		self.host = host
		self.questions = questions
	}

	// MARK: - Conversations

	func conversation(for connection: DirectChatSession) -> Conversation? {
		host?.conversationList.first { $0.isDirectChat && $0.directChatConnection === connection }
	}

	func conversation(forNickname nickname: String) -> Conversation? {
		let conversation = host?.findConversation(DirectChatPolicy.conversationName(for: nickname))
		return conversation?.isDirectChat == true ? conversation : nil
	}

	/// The conversation for a new chat with `nickname`; one still running there
	/// is closed.
	func prepareConversation(forNickname nickname: String) -> Conversation? {
		guard let conversation = host?.findConversationOrCreate(
			DirectChatPolicy.conversationName(for: nickname), as: .directChat
		) else { return nil }
		conversation.closeDirectChatConnection()
		if conversation.isActive {
			conversation.deactivate()
		}
		return conversation
	}

	// MARK: - Offers

	/// Puts a `DCC CHAT` or `SCHAT` offer to the user, unless it is malformed or
	/// the settings refuse it.
	func receiveOffer(from sender: String, text: String) {
		guard let host else { return }
		guard let offer = DirectChatPolicy.parseOffer(text) else {
			host.printDirectConnectionLine(String(localized: .IRC.glasstualHasReceivedADccRequest(sender)))
			return
		}
		if offer.isSecure, host.environment.settings.fileTransferAcceptsSecureOffers == false {
			host.printDirectConnectionLine(String(localized: .IRC.secureChatOfferDeclinedBySetting(sender)))
			return
		}

		let allowsPrivateNetworks = host.environment.settings.fileTransferAllowsPrivateNetworkPeers
		if DirectChatPolicy.isDialable(offer, allowingPrivateNetworks: allowsPrivateNetworks) == false {
			DirectConnectionLog.chat.error("Refused a DCC CHAT offer for an address that is not dialled")
			host.printDebugInformation(
				toConsole: PublicAddressPolicy.scope(of: offer.address) == .privateNetwork
					? ConnectionSafetyStrings.FileTransfer.refusedPrivateAddress(sender: sender, address: offer.address)
					: ConnectionSafetyStrings.DirectChat.refusedAddress(sender: sender, address: offer.address)
			)
			return
		}

		host.printDirectConnectionLine(offer.isSecure
			? String(localized: .IRC.wantsToStartASecureDirectChat(sender))
			: String(localized: .IRC.wantsToStartADirectChat(sender)))

		let isAsked = questions.ask(aboutChat: DCCChatOfferQuestion(
			sender: sender,
			offer: offer
		)) { [weak self] accepted, isSameConnection in
			self?.answerOffer(offer, from: sender, accepted: accepted, isSameConnection: isSameConnection)
		}
		if isAsked == false {
			host.printDebugInformation(toConsole: String(localized: .IRC.dccTooManyQuestions(sender)))
		}
	}

	/// Opens the chat the user accepted. An answer that arrives after the
	/// connection the offer came over has gone opens nothing.
	private func answerOffer(_ offer: DirectChatOffer, from sender: String, accepted: Bool, isSameConnection: Bool) {
		guard accepted else {
			host?.printDirectConnectionLine(String(localized: .IRC.declinedDirectChatRequest(sender)))
			return
		}
		guard isSameConnection else { return }
		if offer.isPassive {
			open(withNickname: sender, listeningWithToken: offer.token, offeredAddress: offer.address, secure: offer.isSecure)
		} else {
			open(withNickname: sender, address: offer.address, port: offer.port, secure: offer.isSecure)
		}
	}

	// MARK: - Opening

	/// Offers `nickname` a chat.
	func start(withNickname nickname: String, secure: Bool) {
		guard let host, !host.nicknameIsMyself(nickname) else { return }
		open(withNickname: nickname, listeningWithToken: nil, secure: secure)
	}

	/// Dials the peer at the address its offer named.
	func open(withNickname nickname: String, address: String, port: UInt16, secure: Bool = false) {
		guard let host, let conversation = prepareConversation(forNickname: nickname) else { return }
		let connection = DirectChatSession.connection(
			toPeer: nickname, address: address, port: port, secure: secure, onSession: host.owningSession
		)
		conversation.directChatConnection = connection
		host.printDebugInformation(
			String(localized: .IRC.connectingToForADirectChat(nickname, address, String(port))),
			in: conversation
		)
		host.environment.output?.select(conversation)
		connection.open()
	}

	/// Waits for the peer to dial, and tells it where once that is known.
	private func open(
		withNickname nickname: String,
		listeningWithToken token: String?,
		offeredAddress: String? = nil,
		secure: Bool
	) {
		guard let host, let conversation = prepareConversation(forNickname: nickname) else { return }
		let connection = DirectChatSession.listeningConnection(
			forPeer: nickname, token: token, offeredAddress: offeredAddress, secure: secure, onSession: host.owningSession
		)
		conversation.directChatConnection = connection
		let offering = secure
			? String(localized: .IRC.offeringASecureDirectChat(nickname))
			: String(localized: .IRC.offeringADirectChat(nickname))
		host.printDebugInformation(offering, in: conversation)
		host.environment.output?.select(conversation)
		connection.open()
	}

	// MARK: - Sending

	func send(_ text: NSAttributedString, as command: RemoteCommand, to conversation: Conversation) {
		guard let host else { return }
		guard let connection = conversation.directChatConnection, connection.isConnected else {
			host.printDebugInformation(String(localized: .IRC.directChatIsNotConnected), in: conversation)
			return
		}
		let isAction = command == .privmsgAction
		let lineType: ChatLineKind = isAction ? .action : .privateMessage
		var cursor = OutboundTextCursor(text)
		host.enqueueOutboundText(conversations: [conversation]) { session in
			guard conversation.directChatConnection === connection, connection.isConnected,
			      let message = cursor.next(for: conversation.name, on: session, as: lineType) else { return false }
			if isAction {
				connection.sendAction(message)
			} else {
				connection.sendLine(message)
			}
			session.printDirectChatMessage(message, by: session.userNickname, in: conversation, as: lineType)
			return true
		}
	}
}

// MARK: - Events of a chat's connection

extension DirectChatRouter {
	/// Offers the chat now that its listener is known by a port and `address`,
	/// or gives it up when no address could be found.
	func connection(_ connection: DirectChatSession, isReachableAt address: String?) {
		guard let host, let conversation = conversation(for: connection) else {
			connection.close()
			return
		}
		let nickname = connection.peerNickname
		guard let address = address.flatMap(DCCWireFormat.wireAddress), host.isLoggedIn else {
			host.printDebugInformation(String(localized: .IRC.couldNotDetermineAnAddress(nickname)), in: conversation)
			conversation.closeDirectChatConnection()
			return
		}
		let arguments = DirectChatPolicy.listeningArguments(
			address: address, port: connection.hostPort, token: connection.transferToken
		)
		let verb: DCCCommand = connection.isSecure ? .secureChat : .chat
		host.sendCTCPQuery(nickname, command: verb.ctcpCommand, text: arguments)
		host.printDebugInformation(
			String(localized: .IRC.waitingForToConnectOnPort(nickname, String(connection.hostPort))),
			in: conversation
		)
	}

	func connectionDidConnect(_ connection: DirectChatSession) {
		guard let host, let conversation = conversation(for: connection) else {
			connection.close()
			return
		}
		conversation.activate()
		host.environment.output?.sidebarNeedsRefresh()
		host.environment.output?.updateTitle(for: conversation)
		host.printDebugInformation(
			DirectChatPolicy.establishedNotice(peer: connection.peerNickname, secureSession: connection.secureSession),
			in: conversation
		)
	}

	func connection(_ connection: DirectChatSession, didReceiveMessage message: String, isAction: Bool) {
		guard let host, let conversation = conversation(for: connection) else { return }
		let nickname = connection.peerNickname
		let lineType: ChatLineKind = isAction ? .action : .privateMessage
		host.printDirectChatMessage(message, by: nickname, in: conversation, as: lineType)
		host.notifyDirectChatMessage(message, from: nickname, in: conversation, as: lineType)
	}

	func connection(_ connection: DirectChatSession, didCloseWithError error: DCCTransferError?) {
		guard let host, let conversation = conversation(for: connection) else { return }
		conversation.directChatConnection = nil
		host.printDebugInformation(
			DirectChatPolicy.closedNotice(peer: connection.peerNickname, error: error), in: conversation
		)
		if conversation.isActive {
			conversation.deactivate()
		}
		host.environment.output?.sidebarNeedsRefresh()
		host.environment.output?.updateTitle(for: conversation)
	}
}
