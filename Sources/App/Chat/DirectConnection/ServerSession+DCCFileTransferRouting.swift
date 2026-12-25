// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

/** Where a parsed `DCC` request ends up: a transfer in the file-transfer
 feature, a notification and a line in the transcript. */
extension ServerSession {
	/// The feature that owns this session's file transfers, resolved the same
	/// way the session resolves its other presenters. `nil` when there is no
	/// one to take a transfer — tests, teardown — which is what makes a session
	/// constructible without the file-transfer window.
	var fileTransfers: (any FileTransferPresenting)? {
		environment.services.fileTransfers
	}

	func notifyFileTransfer(
		_ type: UserNotificationEvent,
		nickname: String,
		filename: String,
		filesize totalFilesize: UInt64,
		requestIdentifier identifier: String
	) {
		let description = type.fileTransferBody(filename: filename, byteCount: totalFilesize)

		notifyEvent(
			type,
			lineType: .undefined,
			target: nil,
			nickname: nickname,
			text: description,
			/* The connection is named so the notification groups with the rest
				of its connection's, and so the Accept and Decline it offers can
				find the transfer they belong to. */
			userInfo: UserNotificationPayload(
				sessionIdentifier: uniqueIdentifier,
				fileTransferIdentifier: identifier,
				fileTransferEventRawValue: Int(type.rawValue)
			)
		)
	}

	func receivedDCCQuery(_ message: Message, text: String, ignoreInfo: AddressBookEntry?) {
		guard isLoggedIn, ignoreInfo?.ignoreFileTransferRequests != true,
		      let target = message.params.first, nicknameIsMyself(target),
		      let sender = message.senderNickname
		else { return }
		let uppercased = text.uppercased()
		if uppercased.hasPrefix("CHAT ") || uppercased.hasPrefix("SCHAT ") {
			receivedDCCChatQuery(sender, text: text)
			return
		}
		guard let request = DCCFileTransferRequestParser.parse(text) else {
			printInvalidDCCRequest(from: sender)
			return
		}
		/* The account is the offer's own, and only a server that negotiated
		 `account-tag` is vouching for the tag; see `updateUserIdentity`. */
		let account = isCapabilityEnabled(.accountTag) ? IdentityPolicy.account(fromWireValue: message.senderAccount) : nil
		processFileTransferRequest(request, sender: sender, hostmask: message.senderHostmask, account: account)
	}

	/// Counts an unsolicited offer from `sender` against the throttle, and says
	/// whether it may be taken.
	func admitsDCCOffer(from sender: String) -> Bool {
		guard dccOfferThrottle.recordOffer(from: supportInfo.casefoldString(sender), at: Date()) else {
			DirectConnectionLog.transfer.notice("Dropped a DCC offer past the offer throttle")
			return false
		}
		return true
	}

	/** Whether `nickname` is a person this user has told the address book to
	 track, and the person using the nickname right now is that person.

	 A nickname is not an identity: anyone can take one, including right after
	 its owner leaves. A tracking entry for the nickname is therefore not
	 enough. The sender must also be shown to be the person the entry names,
	 either by the services account the server reports for them or by the
	 `user@host` the entry itself pins. An offer from anyone else is still
	 listed for the user to accept, but it does not download on its own,
	 however the automatic download is set. */
	func isKnownFileTransferPeer(_ nickname: String, senderHostmask: String?, senderAccount: String?) -> Bool {
		guard let entry = findUserTrackingAddressBookEntry(forNickname: nickname) else {
			return false
		}

		return FileTransferPeerTrust.isTrusted(
			senderHostmask: senderHostmask,
			senderAccount: senderAccount ?? cachedAccount(of: nickname, ifSender: senderHostmask),
			trackedNickname: nickname,
			entryHostmask: entry.hostmask,
			caseMapping: supportInfo.caseMapping
		)
	}

	/** The services account the directory holds for `nickname`, but only when
	 the directory's entry is the person who sent the message: their
	 `nick!user@host` is the same, compared case-insensitively. A nickname can
	 change hands without the directory hearing of it, and an account cached
	 for its last holder says nothing about whoever uses it now. */
	func cachedAccount(of nickname: String, ifSender senderHostmask: String?) -> String? {
		guard let senderHostmask, let user = findUser(nickname), let cached = user.hostmask,
		      supportInfo.casefoldString(cached) == supportInfo.casefoldString(senderHostmask)
		else { return nil }
		return user.account
	}

	func receivedDCCSend(
		_ nickname: String,
		filename: String,
		address: String,
		port: UInt16,
		filesize totalFilesize: UInt64,
		token transferToken: String?,
		security: DCCOfferSecurity = .plain,
		hostmask: String? = nil,
		account: String? = nil
	) {
		/* An offer answering one of the user's own XDCC requests was asked for,
		 so it does not spend the budget meant for unsolicited ones. */
		let requested = matchXDCCRequest(nickname: nickname, hostmask: hostmask, filename: filename, filesize: totalFilesize)
		if requested == nil, admitsDCCOffer(from: nickname) == false {
			printDebugInformation(toConsole: String(localized: .IRC.dccOfferThrottled(nickname, filename)))
			return
		}
		if security == .secure, environment.settings.fileTransferAcceptsSecureOffers == false {
			print(String(localized: .IRC.secureFileOfferDeclinedBySetting(nickname, filename)), by: nil, in: nil,
			      as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
			return
		}
		let size = LocalizedByteCount.formatted(totalFilesize)
		print(
			security == .secure
				? String(localized: .IRC.receivedSecureFileTransferRequest(nickname, filename, size))
				: String(localized: .IRC.receivedFileTransferRequest(nickname, filename, size)),
			by: nil,
			in: nil,
			as: .dccFileTransfer, command: ChatLineFormat.defaultCommand
		)
		/* An offer answering one of the user's own XDCC requests is labelled
		 as such and, when the user said so, counts as coming from someone they
		 know. It is listed on exactly the terms any other offer is. */
		if let requested {
			print(String(localized: .IRC.xdccOfferMatched(nickname, Self.xdccLabel(for: requested))), by: nil, in: nil,
			      as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
		}
		guard environment.settings.fileTransferRequestReplyAction != .ignore else {
			if let requested {
				print(String(localized: .IRC.xdccIgnoredBySetting(Self.xdccLabel(for: requested), nickname)), by: nil, in: nil,
				      as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
			}
			return
		}
		/* Only a request bound to the bot's host vouches for the sender: one
		 matched on nickname alone may be answered by whoever took it. */
		let peerIsKnown = isKnownFileTransferPeer(nickname, senderHostmask: hostmask, senderAccount: account)
			|| (requested?.isBoundToHost == true && environment.settings.xdccRequestsAreKnownPeers)
		guard let fileTransfers, let identifier = fileTransfers.addReceiver(
			for: self, nickname: nickname, address: address, port: port,
			filename: filename, filesize: totalFilesize, token: transferToken, security: security,
			origin: requested.map { .xdcc(requestID: $0.id, pack: $0.pack) } ?? .offer,
			peerIsKnown: peerIsKnown
		)
		else { return }
		notifyFileTransfer(
			.fileTransferReceiveRequested,
			nickname: nickname,
			filename: filename,
			filesize: totalFilesize,
			requestIdentifier: identifier
		)
	}

	func sendFileResume(
		_ nickname: String, port: UInt16, filename: String, filesize: UInt64, token: String?
	) {
		sendCTCPQuery(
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
		sendCTCPQuery(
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
		security: DCCOfferSecurity = .plain
	) {
		guard let address = DCCWireFormat.wireAddress(address) else {
			DirectConnectionLog.transfer.error("The address to offer a file at is invalid")
			return
		}
		let arguments = DCCFileTransferRequestParser.sendArguments(
			filename: filename, address: address, port: port, filesize: filesize, token: token
		)
		sendCTCPQuery(nickname, command: DCCCommand.offer(for: security).ctcpCommand, text: arguments)
		let size = LocalizedByteCount.formatted(filesize)
		print(
			security == .secure
				? String(localized: .IRC.tryingSecureFileTransfer(nickname, filename, size))
				: String(localized: .IRC.tryingFileTransfer(nickname, filename, size)),
			by: nil,
			in: nil,
			as: .dccFileTransfer, command: ChatLineFormat.defaultCommand
		)
	}

	private func processFileTransferRequest(
		_ request: DCCFileTransferRequest, sender: String, hostmask: String?, account: String?
	) {
		switch request {
		case let .unsupported(verb):
			/* Each decline is a line in front of the user, so a flood of them is
			 throttled like any other offer. */
			guard admitsDCCOffer(from: sender) else { return }
			print(String(localized: .IRC.declinedUnsupportedDccOffer(sender, verb)), by: nil, in: nil,
			      as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
		case let .send(filename, address, port, filesize, token, security):
			/* An active offer decides which host the session dials, so a peer
			 must not be able to point it at loopback, nor at a private network
			 the user has not allowed. A passive one, with port zero, is dialled
			 by the peer instead, and a peer behind NAT names the private address
			 it knows itself by. */
			guard port == 0 || DCCWireFormat.accepts(
				address, allowingPrivateNetworks: environment.settings.fileTransferAllowsPrivateNetworkPeers
			) else {
				refuseFileTransferOffer(from: sender, address: address)
				return
			}
			guard let token else {
				receivedDCCSend(
					sender, filename: filename, address: address, port: port, filesize: filesize,
					token: nil, security: security, hostmask: hostmask, account: account
				)
				return
			}
			if port == 0 {
				/* A passive offer naming a token one of our own offers is already
				 waiting on is not an answer to it: ours is the one that asked. */
				guard fileTransfers?.sentOfferExists(
					withToken: token, on: self, peerNickname: sender, filename: filename
				) != true else {
					printInvalidDCCRequest(from: sender)
					return
				}
				receivedDCCSend(
					sender, filename: filename, address: address, port: port,
					filesize: filesize, token: token, security: security, hostmask: hostmask, account: account
				)
				return
			}
			/* A reply to a reverse offer of ours has to be of the same kind: an
			 SSEND token answered by a SEND would carry the file in plain. */
			guard fileTransfers?.sentOfferAccepted(
				withToken: token, on: self, peerNickname: sender, filename: filename,
				address: address, port: port, filesize: filesize, security: security
			) == true else {
				printInvalidDCCRequest(from: sender)
				return
			}
		case let .resume(filename, port, position, token):
			guard fileTransfers?.resumeRequested(
				at: position, on: self, peerNickname: sender, filename: filename, port: port, token: token
			) == true else {
				printInvalidDCCRequest(from: sender)
				return
			}
		case let .accept(filename, port, position, token):
			guard fileTransfers?.resumeAccepted(
				at: position, on: self, peerNickname: sender, filename: filename, port: port, token: token
			) == true else {
				printInvalidDCCRequest(from: sender)
				return
			}
		}
	}

	/// Says which address was refused, and how to allow it when that is up to
	/// the user. Each refusal is a line, so it counts against the throttle.
	private func refuseFileTransferOffer(from sender: String, address: String) {
		DirectConnectionLog.transfer.error("Refused a DCC SEND offer for an address that is not dialled")
		guard admitsDCCOffer(from: sender) else { return }
		let notice = PublicAddressPolicy.scope(of: address) == .privateNetwork
			? ConnectionSafetyStrings.FileTransfer.refusedPrivateAddress(sender: sender, address: address)
			: ConnectionSafetyStrings.FileTransfer.refusedAddress(sender: sender, address: address)
		print(notice, by: nil, in: nil, as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
	}

	private func printInvalidDCCRequest(from sender: String) {
		DirectConnectionLog.transfer.error("Rejected an invalid DCC file-transfer request from \(sender, privacy: .private(mask: .hash))")
		print(String(localized: .IRC.glasstualHasReceivedADccRequest(sender)), by: nil, in: nil,
		      as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
	}
}
