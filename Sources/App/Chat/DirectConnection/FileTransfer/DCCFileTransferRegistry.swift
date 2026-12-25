// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Observation

/** Every transfer, sent or received, and which of them a peer's `DCC` request
 is about.

 Anyone on any connected network can send a request, and it only says a
 nickname, a port, a filename and a token. A request therefore has to agree with
 a transfer about the network it arrived on and the person it is with, as well
 as about the port or the token, and finds only a transfer in a state to answer
 it. No transfer is handed back for a request: each answer is whether it was
 acted on, which is what decides if the connection prints it as invalid. */
@Observable
final class DCCFileTransferRegistry {
	/// Newest first.
	private(set) var transfers: [DCCFileTransfer] = []
	/// The feature that lists the transfers and chooses where downloads go.
	@ObservationIgnored weak var presenter: (any FileTransferPresenting)?

	/// Ticks while bytes are moving, so every transfer's speed and time
	/// remaining are measured on one cadence.
	@ObservationIgnored private lazy var maintenanceTimer = SessionTimer { [weak self] _ in
		self?.activeTransfers.forEach { $0.onMaintenanceTimer() }
	}

	func transfer(withUniqueIdentifier identifier: String) -> DCCFileTransfer? {
		transfers.first { $0.uniqueIdentifier == identifier }
	}

	// MARK: - Listing transfers

	/// Lists a transfer first.
	func add(_ transfer: DCCFileTransfer) {
		transfers.insert(transfer, at: 0)
	}

	func remove(_ removedTransfers: [DCCFileTransfer]) {
		let identifiers = Set(removedTransfers.map(\.uniqueIdentifier))
		transfers.removeAll { identifiers.contains($0.uniqueIdentifier) }
	}

	/** Lists a peer's offer of a file.

	 An offer of a file there is a part of already, from the same person, goes on
	 in the transfer that has the part, which moves to the top. `nil` when the name leaves nothing to
	 write a file under, or when ``hasRoomForReceiver`` is false. */
	func addReceiver(
		for session: ServerSession,
		nickname: String,
		address: String,
		port: UInt16,
		filename: String,
		filesize: UInt64,
		token: String?,
		security: DCCOfferSecurity,
		origin: FileTransferOrigin,
		identity: DCCPeerIdentity = .unknown
	) -> DCCFileTransfer? {
		guard hasRoomForReceiver else { return nil }

		let file = DCCOfferKey(peer: DCCTransferPeer(nickname: nickname, on: session), filename: filename.safeFilename)
		if let partial = transfers.first(where: {
			$0.canAdopt(file, by: identity, filesize: filesize, security: security)
		}) {
			partial.adopt(DCCPeerEndpoint(address: address, port: port), from: identity, token: token, origin: origin)
			transfers.removeAll { $0 === partial }
			add(partial)
			return partial
		}

		let transfer = DCCFileTransfer.receiver(
			for: session, registry: self, nickname: nickname, address: address, port: port,
			filename: filename, filesize: filesize, token: token, security: security, origin: origin,
			identity: identity
		)
		if let transfer {
			add(transfer)
		}
		return transfer
	}

	// MARK: - Limits

	/// Whether another download may be listed.
	var hasRoomForReceiver: Bool {
		receiverCount < FileTransferLimits.receiverHardLimit
	}

	/** How many downloads are actually in flight or still waiting to start.

	 Fresh offers are stopped until the user accepts them. They must count too,
	 or a peer can add unlimited unanswered offers. Completed and failed
	 transfers stay listed without spending the limit. */
	var receiverCount: Int {
		transfers.count(where: Self.hasDownloadAhead)
	}

	private static func hasDownloadAhead(_ transfer: DCCFileTransfer) -> Bool {
		transfer.role.isSender == false && (transfer.phase.isRunning || transfer.phase == .stopped)
	}

	/// How many bytes the downloads that are running, negotiating or still
	/// unanswered have left to write, which is what a new offer has to find
	/// room beside. `excluding` is the transfer whose own size the caller adds
	/// separately: the candidate is already in the list when either check
	/// runs, and counting it here would charge it to itself twice.
	func pendingReceiveByteCount(excluding: DCCFileTransfer? = nil) -> UInt64 {
		transfers.reduce(into: UInt64(0)) { total, transfer in
			guard transfer !== excluding, Self.hasDownloadAhead(transfer) else { return }
			// The sizes are whatever the peers claimed, so their sum may not fit.
			total = total.addingSaturating(transfer.remainingByteCount)
		}
	}

	// MARK: - Progress

	private var activeTransfers: [DCCFileTransfer] {
		transfers.filter(\.phase.isActive)
	}

	/// Runs the maintenance timer while a transfer is moving bytes. A transfer
	/// calls this when it starts or stops doing so.
	func updateMaintenanceTimer() {
		guard activeTransfers.isEmpty == false else {
			maintenanceTimer.stop()
			return
		}

		maintenanceTimer.startIfIdle(FileTransferLimits.maintenanceInterval, repeats: true)
	}
}

// MARK: - Which transfer a peer's request is about

extension DCCFileTransferRegistry {
	/// Whether any transfer, on any network, goes by `token`.
	func isTokenInUse(_ token: String) -> Bool {
		transfers.contains { $0.token == token }
	}

	/// Whether an offer of this side's for `file` goes by `token`.
	func sentOfferExists(token: String, file: DCCOfferKey) -> Bool {
		sentOffer(token: token, file: file) != nil
	}

	/** `DCC SEND` or `SSEND` answering a reverse offer of ours: the peer is
	 listening at `endpoint`, and the offer it names dials it.

	 `false` when no offer of ours is waiting on that token, or the one it names
	 disagrees about the file or about whether it is secure, in which case the
	 request is not one we sent for. A secure offer is never answered in plain,
	 nor a plain one over TLS. */
	func acceptSentOffer(
		token: String, file: DCCOfferKey, filesize: UInt64, security: DCCOfferSecurity, endpoint: DCCPeerEndpoint
	) -> Bool {
		guard let transfer = sentOffer(token: token, file: file),
		      transfer.security == security,
		      transfer.phase == .negotiating(.waitingForPeer),
		      transfer.totalFilesize == filesize
		else {
			return false
		}

		transfer.didReceiveSendRequest(endpoint)

		return true
	}

	/// `DCC RESUME`: the peer asks for the rest of a file we are sending, from
	/// `position`. `false` when no transfer of ours is in a state to answer it.
	func resumeRequested(at position: UInt64, by request: DCCResumeRequest) -> Bool {
		guard let transfer = transfer(
			for: request, where: { $0.role.isSender && $0.phase == .negotiating(.waitingForPeer) }
		) else {
			return false
		}

		transfer.didReceiveResumeRequest(position)

		return true
	}

	/// `DCC ACCEPT`: the peer agreed to the resume we asked for. `false` when no
	/// transfer of ours is waiting for that answer.
	func resumeAccepted(at position: UInt64, by request: DCCResumeRequest) -> Bool {
		guard let transfer = transfer(
			for: request, where: { !$0.role.isSender && $0.phase == .negotiating(.awaitingResumeAccept) }
		) else {
			return false
		}

		transfer.didReceiveResumeAccept(position)

		return true
	}

	/// The reverse offer of ours a `SEND` answers. The answer echoes the name we
	/// sent, which crossed the wire in its sanitised form.
	private func sentOffer(token: String, file: DCCOfferKey) -> DCCFileTransfer? {
		transfers.first {
			$0.token == token && $0.role.isSender && $0.wireFilename == file.filename && $0.isWith(file.peer)
		}
	}

	/** The transfer a `RESUME` or `ACCEPT` is about, among those that can answer.

	 A reverse transfer is named by its token and carries no port; a plain one by
	 the port it negotiated. A request that names both, or neither, names nothing.

	 A port on its own identifies nothing: it is unique to neither a network nor
	 a peer, so the session and the peer's nickname have to agree as well. The
	 filename does not: several clients, mIRC among them, write `file.ext`
	 whatever the file is called. It only decides between transfers that agree on
	 everything else. */
	private func transfer(
		for request: DCCResumeRequest, where isWaiting: (DCCFileTransfer) -> Bool
	) -> DCCFileTransfer? {
		guard (request.token == nil) == (request.port > 0) else { return nil }

		let candidates = transfers.filter { transfer in
			let isNamed = if let token = request.token {
				transfer.token == token
			} else {
				transfer.negotiatedPort == request.port
			}
			return isNamed && isWaiting(transfer) && transfer.isWith(request.file.peer)
		}

		return candidates.count > 1
			? candidates.first { $0.wireFilename == request.file.filename }
			: candidates.first
	}
}

extension UInt64 {
	/// The sum, or the largest value when that does not fit.
	func addingSaturating(_ other: UInt64) -> UInt64 {
		let (sum, overflow) = addingReportingOverflow(other)
		return overflow ? .max : sum
	}
}
