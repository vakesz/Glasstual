// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the connection asks of the transfer list on the strength of a `DCC`
 request, and which listed transfer each request is about.

 The connection has only what the request said — a nickname, a port, a filename,
 a token — so working out which row it belongs to, and whether that row is in a
 state to answer, is the feature's half of the seam. Nothing here hands a
 transfer back: each answer is whether the request was acted on, which is what
 decides if the connection prints it as invalid instead. */
extension FileTransferStore: FileTransferPresenting {
	func sentOfferExists(withToken token: String, on session: ServerSession, peerNickname: String, filename: String) -> Bool {
		fileTransferSender(
			matchingToken: token, session: session, peerNickname: peerNickname, filename: filename
		) != nil
	}

	func sentOfferAccepted(
		withToken token: String,
		on session: ServerSession,
		peerNickname: String,
		filename: String,
		address: String,
		port: UInt16,
		filesize: UInt64,
		security: DCCOfferSecurity = .plain
	) -> Bool {
		guard let transfer = fileTransferSender(
			matchingToken: token, session: session, peerNickname: peerNickname, filename: filename
		),
			transfer.security == security,
			transfer.phase == .negotiating(.waitingForPeer),
			transfer.totalFilesize == filesize
		else {
			return false
		}

		transfer.didReceiveSendRequest(address, port: port)

		return true
	}

	func resumeRequested(
		at position: UInt64,
		on session: ServerSession,
		peerNickname: String,
		filename: String,
		port: UInt16,
		token: String?
	) -> Bool {
		guard let transfer = fileTransfer(
			matchingPort: port, token: token, session: session, peerNickname: peerNickname, filename: filename,
			where: { $0.role.isSender && $0.phase == .negotiating(.waitingForPeer) }
		) else {
			return false
		}

		transfer.didReceiveResumeRequest(position)

		return true
	}

	func resumeAccepted(
		at position: UInt64,
		on session: ServerSession,
		peerNickname: String,
		filename: String,
		port: UInt16,
		token: String?
	) -> Bool {
		guard let transfer = fileTransfer(
			matchingPort: port, token: token, session: session, peerNickname: peerNickname, filename: filename,
			where: { !$0.role.isSender && $0.phase == .negotiating(.awaitingResumeAccept) }
		) else {
			return false
		}

		transfer.didReceiveResumeAccept(position)

		return true
	}

	/** The transfer a `RESUME` or `ACCEPT` is about, among those that can answer.

	 A reverse transfer is named by its token and carries no port; a plain one by
	 the port it negotiated. A request that names both, or neither, names nothing.

	 A port on its own identifies nothing: it is unique to neither a network nor
	 a peer, so the session and the peer's nickname have to agree as well. The
	 filename does not: several clients, mIRC among them, write `file.ext`
	 whatever the file is called. It only decides between transfers that agree on
	 everything else. */
	private func fileTransfer(
		matchingPort port: UInt16,
		token: String?,
		session: ServerSession,
		peerNickname: String,
		filename: String,
		where isWaiting: (FileTransfer) -> Bool
	) -> FileTransfer? {
		guard (token == nil) == (port > 0) else { return nil }

		let candidates = model.transfers.filter { transfer in
			let isNamed = if let token {
				transfer.token == token
			} else {
				transfer.negotiatedPort == port
			}
			return isNamed && isWaiting(transfer) && Self.isTransfer(transfer, with: peerNickname, on: session)
		}

		return candidates.count > 1 ? candidates.first { $0.wireFilename == filename } : candidates.first
	}
}

// MARK: - Which listed transfer a request is about

extension FileTransferStore {
	/// Whether `transfer` is with the person called `nickname` on `session`.
	private static func isTransfer(_ transfer: FileTransfer, with nickname: String, on session: ServerSession) -> Bool {
		transfer.sessionId == session.uniqueIdentifier
			&& session.supportInfo.casefoldString(transfer.peerNickname) == session.supportInfo.casefoldString(nickname)
	}

	func fileTransfer(withUniqueIdentifier identifier: String) -> FileTransfer? {
		model.transfers.first { $0.uniqueIdentifier == identifier }
	}

	func fileTransferExists(withToken token: String) -> Bool {
		model.transfers.contains { $0.token == token }
	}

	/// The reverse offer of ours a `SEND` answers. The answer echoes the name we
	/// sent, which crossed the wire in its sanitised form.
	private func fileTransferSender(
		matchingToken token: String,
		session: ServerSession,
		peerNickname: String,
		filename: String
	) -> FileTransfer? {
		model.transfers.first {
			$0.token == token && $0.role.isSender && $0.wireFilename == filename
				&& Self.isTransfer($0, with: peerNickname, on: session)
		}
	}
}
