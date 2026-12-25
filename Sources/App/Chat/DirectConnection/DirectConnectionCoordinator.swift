// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol
import os

/** The files and chats one session's users offer each other over DCC.

 A parsed `DCC` request ends up here: as a transfer in
 ``DCCFileTransferRegistry``, a notification and a line in the transcript, or as a chat
 (``DirectChatRouter``). Offers nobody asked for are throttled, and the
 questions they raise wait in ``DCCQuestions``. */
final class DirectConnectionCoordinator {
	private weak var host: (any DirectConnectionHost)?
	private let xdcc: XDCCRequester
	/// The questions about connections waiting on the user.
	let questions: DCCQuestions
	let chats: DirectChatRouter
	/// How many unsolicited offers this session has taken lately.
	private var offerThrottle = DCCOfferThrottle()

	init(host: any DirectConnectionHost & DirectChatHost & DCCQuestionHost, xdcc: XDCCRequester) {
		self.host = host
		self.xdcc = xdcc
		questions = DCCQuestions(host: host)
		chats = DirectChatRouter(host: host, questions: questions)
	}

	/// `/dcc`, with what was typed after it.
	func perform(_ input: CommandArguments, command: String, targetConversation: Conversation?) {
		guard let host else { return }
		perform(input, command: command, targetConversation: targetConversation, on: host)
	}

	/// The connection ended, and what was asked on it with it. Transfers and
	/// chats have connections of their own.
	func connectionDidReset() {
		questions.refuseAll()
	}

	// MARK: - Receiving offers

	func receive(_ message: Message, text: String, ignoreInfo: AddressBookEntry?) {
		guard let host, host.isLoggedIn, ignoreInfo?.ignoreFileTransferRequests != true,
		      let target = message.params.first, host.nicknameIsMyself(target),
		      let sender = message.senderNickname
		else { return }
		let uppercased = text.uppercased()
		if uppercased.hasPrefix("CHAT ") || uppercased.hasPrefix("SCHAT ") {
			receiveChatOffer(from: sender, text: text)
			return
		}
		guard let request = DCCFileTransferRequestParser.parse(text) else {
			printInvalidRequest(from: sender, on: host)
			return
		}
		/* The account is the offer's own, and only a server that negotiated
		 `account-tag` is vouching for the tag; see `updateUserIdentity`. */
		let account = host.isCapabilityEnabled(.accountTag)
			? IdentityPolicy.account(fromWireValue: message.senderAccount) : nil
		process(request, sender: sender, hostmask: message.senderHostmask, account: account, on: host)
	}

	func receiveChatOffer(from sender: String, text: String) {
		/* Each offer puts a prompt or at least a line in front of the user, so a
		 flood of them is dropped here, before either is made. */
		guard let host, admitsOffer(from: sender, on: host) else { return }
		chats.receiveOffer(from: sender, text: text)
	}

	/// Counts an unsolicited offer from `sender` against the throttle, and says
	/// whether it may be taken.
	private func admitsOffer(from sender: String, on host: any DirectConnectionHost) -> Bool {
		guard offerThrottle.recordOffer(from: host.casefoldNickname(sender), at: Date()) else {
			DirectConnectionLog.transfer.notice("Dropped a DCC offer past the offer throttle")
			return false
		}
		return true
	}

	private func process(
		_ request: DCCFileTransferRequest, sender: String, hostmask: String?, account: String?,
		on host: any DirectConnectionHost
	) {
		let fileTransfers = host.environment.services.fileTransfers
		let peer = DCCTransferPeer(nickname: sender, on: host)
		switch request {
		case let .unsupported(verb):
			/* Each decline is a line in front of the user, so a flood of them is
			 throttled like any other offer. */
			guard admitsOffer(from: sender, on: host) else { return }
			host.printDirectConnectionLine(String(localized: .IRC.declinedUnsupportedDccOffer(sender, verb)))
		case let .send(filename, address, port, filesize, token, security):
			/* An active offer decides which host the session dials, so a peer
			 must not be able to point it at loopback, nor at a private network
			 the user has not allowed. A passive one, with port zero, is dialled
			 by the peer instead, and a peer behind NAT names the private address
			 it knows itself by. */
			guard port == 0 || DCCWireFormat.accepts(
				address, allowingPrivateNetworks: host.environment.settings.fileTransferAllowsPrivateNetworkPeers
			) else {
				refuseOffer(from: sender, address: address, on: host)
				return
			}
			guard let token else {
				receiveSend(
					sender, filename: filename, address: address, port: port, filesize: filesize,
					token: nil, security: security, hostmask: hostmask, account: account, on: host
				)
				return
			}
			if port == 0 {
				/* A passive offer naming a token one of our own offers is already
				 waiting on is not an answer to it: ours is the one that asked. */
				guard fileTransfers.sentOfferExists(
					token: token, file: DCCOfferKey(peer: peer, filename: filename)
				) == false else {
					printInvalidRequest(from: sender, on: host)
					return
				}
				receiveSend(
					sender, filename: filename, address: address, port: port,
					filesize: filesize, token: token, security: security, hostmask: hostmask, account: account, on: host
				)
				return
			}
			/* A reply to a reverse offer of ours has to be of the same kind: an
			 SSEND token answered by a SEND would carry the file in plain. */
			guard fileTransfers.acceptSentOffer(
				token: token, file: DCCOfferKey(peer: peer, filename: filename), filesize: filesize, security: security,
				endpoint: DCCPeerEndpoint(address: address, port: port)
			) else {
				printInvalidRequest(from: sender, on: host)
				return
			}
		case let .resume(filename, port, position, token):
			guard fileTransfers.resumeRequested(at: position, by: DCCResumeRequest(
				file: DCCOfferKey(peer: peer, filename: filename), port: port, token: token
			)) else {
				printInvalidRequest(from: sender, on: host)
				return
			}
		case let .accept(filename, port, position, token):
			guard fileTransfers.resumeAccepted(at: position, by: DCCResumeRequest(
				file: DCCOfferKey(peer: peer, filename: filename), port: port, token: token
			)) else {
				printInvalidRequest(from: sender, on: host)
				return
			}
		}
	}

	private func receiveSend(
		_ nickname: String,
		filename: String,
		address: String,
		port: UInt16,
		filesize totalFilesize: UInt64,
		token transferToken: String?,
		security: DCCOfferSecurity,
		hostmask: String?,
		account: String?,
		on host: any DirectConnectionHost
	) {
		let settings = host.environment.settings
		/* An offer answering one of the user's own XDCC requests was asked for,
		 so it does not spend the budget meant for unsolicited ones. */
		let requested = xdcc.match(nickname: nickname, hostmask: hostmask, filename: filename, filesize: totalFilesize)
		if requested == nil, admitsOffer(from: nickname, on: host) == false {
			host.printDebugInformation(toConsole: String(localized: .IRC.dccOfferThrottled(nickname, filename)))
			return
		}
		if security == .secure, settings.fileTransferAcceptsSecureOffers == false {
			host.printDirectConnectionLine(String(localized: .IRC.secureFileOfferDeclinedBySetting(nickname, filename)))
			return
		}
		let size = LocalizedByteCount.formatted(totalFilesize)
		host.printDirectConnectionLine(security == .secure
			? String(localized: .IRC.receivedSecureFileTransferRequest(nickname, filename, size))
			: String(localized: .IRC.receivedFileTransferRequest(nickname, filename, size)))
		/* An offer answering one of the user's own XDCC requests is labelled
		 as such and, when the user said so, counts as coming from someone they
		 know. It is listed on exactly the terms any other offer is. */
		if let requested {
			host.printDirectConnectionLine(String(localized: .IRC.xdccOfferMatched(nickname, XDCCRequester.label(for: requested))))
		}
		guard settings.fileTransferRequestReplyAction != .ignore else {
			if let requested {
				host.printDirectConnectionLine(
					String(localized: .IRC.xdccIgnoredBySetting(XDCCRequester.label(for: requested), nickname))
				)
			}
			return
		}
		/* Only a request bound to the bot's host vouches for the sender: one
		 matched on nickname alone may be answered by whoever took it. */
		let peerIsKnown = isKnownPeer(nickname, senderHostmask: hostmask, senderAccount: account, on: host)
			|| (requested?.isBoundToHost == true && settings.xdccRequestsAreKnownPeers)
		guard let presenter = host.environment.services.fileTransfers.presenter, let identifier = presenter.addReceiver(
			for: host.owningSession, nickname: nickname, endpoint: DCCPeerEndpoint(address: address, port: port),
			filename: filename, filesize: totalFilesize, token: transferToken, security: security,
			origin: requested.map { .xdcc(requestID: $0.id, pack: $0.pack) } ?? .offer,
			identity: DCCPeerIdentity(
				account: account ?? cachedAccount(of: nickname, ifSender: hostmask), hostmask: hostmask
			),
			peerIsKnown: peerIsKnown
		)
		else { return }
		host.notifyFileTransfer(
			.fileTransferReceiveRequested,
			nickname: nickname,
			filename: filename,
			filesize: totalFilesize,
			requestIdentifier: identifier
		)
	}

	/// Says which address was refused, and how to allow it when that is up to
	/// the user. Each refusal is a line, so it counts against the throttle.
	private func refuseOffer(from sender: String, address: String, on host: any DirectConnectionHost) {
		DirectConnectionLog.transfer.error("Refused a DCC SEND offer for an address that is not dialled")
		guard admitsOffer(from: sender, on: host) else { return }
		host.printDirectConnectionLine(PublicAddressPolicy.scope(of: address) == .privateNetwork
			? ConnectionSafetyStrings.FileTransfer.refusedPrivateAddress(sender: sender, address: address)
			: ConnectionSafetyStrings.FileTransfer.refusedAddress(sender: sender, address: address))
	}

	private func printInvalidRequest(from sender: String, on host: any DirectConnectionHost) {
		DirectConnectionLog.transfer.error("Rejected an invalid DCC file-transfer request from \(sender, privacy: .private(mask: .hash))")
		host.printDirectConnectionLine(String(localized: .IRC.glasstualHasReceivedADccRequest(sender)))
	}

	// MARK: - Who offers

	/** Whether `nickname` is a person this user has told the address book to
	 track, and the person using the nickname right now is that person.

	 A nickname is not an identity: anyone can take one, including right after
	 its owner leaves. A tracking entry for the nickname is therefore not
	 enough. The sender must also be shown to be the person the entry names,
	 either by the services account the server reports for them or by the
	 `user@host` the entry itself pins. An offer from anyone else is still
	 listed for the user to accept, but it does not download on its own,
	 however the automatic download is set. */
	private func isKnownPeer(
		_ nickname: String, senderHostmask: String?, senderAccount: String?, on host: any DirectConnectionHost
	) -> Bool {
		guard let entry = host.findUserTrackingAddressBookEntry(forNickname: nickname) else {
			return false
		}

		return FileTransferPeerTrust.isTrusted(
			senderHostmask: senderHostmask,
			senderAccount: senderAccount ?? cachedAccount(of: nickname, ifSender: senderHostmask),
			trackedNickname: nickname,
			entryHostmask: entry.hostmask,
			caseMapping: host.supportInfo.caseMapping
		)
	}

	/** The services account the directory holds for `nickname`, but only when
	 the directory's entry is the person who sent the message: their
	 `nick!user@host` is the same, compared case-insensitively. A nickname can
	 change hands without the directory hearing of it, and an account cached
	 for its last holder says nothing about whoever uses it now. */
	func cachedAccount(of nickname: String, ifSender senderHostmask: String?) -> String? {
		guard let host, let senderHostmask, let user = host.findUser(nickname), let cached = user.hostmask,
		      host.casefoldNickname(cached) == host.casefoldNickname(senderHostmask)
		else { return nil }
		return user.account
	}

	// MARK: - Sending files

	func sendFileResume(
		_ nickname: String, port: UInt16, filename: String, filesize: UInt64, token: String?
	) {
		host?.sendCTCPQuery(
			nickname,
			command: DCCCommand.resume.ctcpCommand,
			text: DCCFileTransferRequestParser.transferArguments(
				filename: filename, port: port, position: filesize, token: token
			)
		)
	}

	func sendFileResumeAccept(
		_ nickname: String, port: UInt16, filename: String, filesize: UInt64, token: String?
	) {
		host?.sendCTCPQuery(
			nickname,
			command: DCCCommand.accept.ctcpCommand,
			text: DCCFileTransferRequestParser.transferArguments(
				filename: filename, port: port, position: filesize, token: token
			)
		)
	}

	/// Offers a file, or answers a reverse offer, under the verb its security
	/// calls for. A secure transfer never goes out as a plain `SEND`.
	func sendFile(
		_ nickname: String, address: String, port: UInt16, filename: String, filesize: UInt64, token: String?,
		security: DCCOfferSecurity
	) {
		guard let host else { return }
		guard let address = DCCWireFormat.wireAddress(address) else {
			DirectConnectionLog.transfer.error("The address to offer a file at is invalid")
			return
		}
		let arguments = DCCFileTransferRequestParser.sendArguments(
			filename: filename, address: address, port: port, filesize: filesize, token: token
		)
		host.sendCTCPQuery(nickname, command: DCCCommand.offer(for: security).ctcpCommand, text: arguments)
		let size = LocalizedByteCount.formatted(filesize)
		host.printDirectConnectionLine(security == .secure
			? String(localized: .IRC.tryingSecureFileTransfer(nickname, filename, size))
			: String(localized: .IRC.tryingFileTransfer(nickname, filename, size)))
	}
}
