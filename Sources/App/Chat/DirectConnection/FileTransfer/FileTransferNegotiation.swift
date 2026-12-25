// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

/** What the negotiation a transfer is in the middle of has in flight.

 Every field is the negotiation's own: the run its tasks belong to, the tasks
 themselves, the port it advertises, the actor moving the bytes and the factory
 it reserves descriptors through. None of it is anything the row or the list has
 business in, so it travels as one value rather than as properties of an
 observed class, and what one negotiation started is dropped in one call. */
struct FileTransferNegotiation {
	/** The run the tasks below belong to.

	 A transfer that was stopped and started again is a new run, and the timeouts
	 and steps the old one left behind must not report into it. */
	var runID = UUID()
	/// Reserving the destination file and seeing how much of it is there,
	/// before any negotiation can name it.
	var filePreparationTask: Task<Void, Never>?
	/// The offset a RESUME asked for being committed.
	var negotiationTask: Task<Void, Never>?
	/// Gives up on an unanswered RESUME without truncating the partial file.
	var resumeRequestTimeout: Task<Void, Never>?
	/// Finds the port and address an offer names, and sends it.
	var offerTask: Task<Void, Never>?
	/// Gives up on a reverse offer the peer never answered.
	var offerTimeout: Task<Void, Never>?
	/// Follows the ``DCCTransfer`` actor's events back onto the main actor.
	var transferEvents: Task<Void, Never>?
	/// The actor moving the bytes, while there is one.
	var transfer: DCCTransfer?
	/// The listening port as the peer can reach it, while there is one.
	var advertisement: DCCPortAdvertisement?
	/// How a descriptor is opened. The real thing, except in tests.
	var fileFactory: @Sendable (URL, Bool, URL?) async throws -> DCCTransferFile = { url, receiving, accessURL in
		try await DCCTransferFile.open(url: url, receiving: receiving, accessURL: accessURL)
	}

	/// Drops the steps and deadlines this negotiation has in flight, so nothing
	/// it started can report into a transfer that has stopped, and gives its
	/// port back to the router.
	mutating func cancelPendingWork() {
		filePreparationTask?.cancel()
		filePreparationTask = nil
		negotiationTask?.cancel()
		negotiationTask = nil
		resumeRequestTimeout?.cancel()
		resumeRequestTimeout = nil
		offerTask?.cancel()
		offerTask = nil
		offerTimeout?.cancel()
		offerTimeout = nil
		advertisement?.close()
		advertisement = nil
	}

	/// Everything the negotiation holds, for a transfer that is going away. The
	/// actor is handed back because cancelling it is a suspension the caller has
	/// to order against the rest of its teardown.
	mutating func tearDown() -> DCCTransfer? {
		cancelPendingWork()
		transferEvents?.cancel()
		transferEvents = nil
		defer { transfer = nil }
		return transfer
	}
}

// MARK: - Starting

extension DCCFileTransfer {
	/// Starts the transfer, or tries it again. `path` is the folder a download
	/// goes to unless it already has one.
	func open(withPath path: String? = nil) {
		guard canStart else { return }
		let restarts = if case .failed(_, retry: .restart) = phase {
			true
		} else {
			false
		}
		if self.path == nil {
			self.path = path
		}

		guard session?.isLoggedIn == true else {
			close(with: .notConnectedToIRC, retry: restarts ? .restart : .resume)
			return
		}

		if role.isSender {
			/* A new offer needs a new agreement. A SEND that answers the current
			 reverse offer does not come through here, and keeps its offset. */
			processedFilesize = 0
			openTransfer()
		} else {
			enter(.negotiating(.preparing))
			negotiation.filePreparationTask = Task { [weak self] in
				await self?.prepareDownload(restarting: restarts)
			}
		}
	}

	/// Settles which file the download writes into, and whether there is a part
	/// of it to resume.
	private func prepareDownload(restarting: Bool) async {
		let run = negotiation.runID
		await stopTask?.value
		guard isCurrent(run) else { return }

		var size = try? await ownedFile?.size()
		guard isCurrent(run) else { return }
		if size == nil {
			/* Nothing was reserved yet, or the partial was moved, deleted or
			 replaced and there is nothing left to go on from. */
			releaseOwnedFile()
			await claimDestinationFile()
			guard isCurrent(run), ownedFile != nil else { return }
			size = 0
		}
		negotiation.filePreparationTask = nil

		let position = restarting ? 0 : size ?? 0
		guard position <= totalFilesize else {
			close(with: .invalidResumePosition, retry: .restart)
			return
		}
		processedFilesize = position
		if position == 0 {
			openTransfer()
		} else {
			requestResume(at: position)
		}
	}

	/// Reserves the file once, under a staged name that nothing else has.
	/// Retries keep the descriptor and the partial bytes.
	func claimDestinationFile() async {
		guard ownedFile == nil, let path else { return }
		let run = negotiation.runID
		do {
			let url = URL(fileURLWithPath: path).appendingPathComponent(wireFilename)
			let file = try await negotiation.fileFactory(
				url, true, destinationAccessURL ?? url.deletingLastPathComponent()
			)
			guard isCurrent(run), ownedFile == nil else {
				await file.close()
				return
			}
			takeOwnership(of: file)
			/* The file already holds the peer's bytes as they arrive, so it is
			 marked now: a transfer that fails or overruns keeps what it wrote. */
			quarantineReceivedFile(at: file.path)
		} catch {
			guard isCurrent(run) else { return }
			/* The folder is forgotten with the failure, so that Try Again asks for
			 another one instead of writing into the same unwritable folder. */
			self.path = nil
			close(with: .transport(.fileUnwritable))
		}
	}

	/// Opens this side of the transfer, from the offset already agreed.
	func openTransfer() {
		beginRun()
		switch role {
		case .sendReverse:
			offerInReverse()
		case .sendListening, .receiveListening:
			listenForPeer()
		case .receiveDialing:
			connectToPeer()
		}
	}

	/// Dials the peer, for a download or for a reverse offer it answered.
	func connectToPeer() {
		enter(.negotiating(.connecting))
		guard let peerEndpoint, !peerEndpoint.address.isEmpty, peerEndpoint.port != 0 else {
			DirectConnectionLog.transfer.error("DCC connection has an invalid host address or port")
			close(with: .transport(.badParameter))
			return
		}
		startTransfer(over: .connect(
			host: peerEndpoint.address,
			port: peerEndpoint.port,
			interfaceName: SettingsKeys.FileTransfers.ipAddressInterfaceName.storedValue,
			timeout: FileTransferLimits.connectTimeout
		))
	}

	private func listenForPeer() {
		enter(.negotiating(.preparing))
		let first = SettingsKeys.FileTransfers.portRangeStart.value
		let last = SettingsKeys.FileTransfers.portRangeEnd.value
		guard first != 0, first <= last else {
			close(with: .transport(.noOpenPort))
			return
		}
		startTransfer(over: .listen(portRange: first ... last))
	}

	private func startTransfer(over endpoint: DCCEndpoint) {
		guard let ownedFile else {
			close(with: .transport(.fileUnreadable))
			return
		}
		/* A sender listens for as long as a person may take to accept. A receiver
		 that listens takes the first arrival, and its peer connects by itself, so
		 its port is open for less. */
		startTransfer(with: DCCTransfer.Config(
			role: role.isSender ? .sender : .receiver,
			endpoint: endpoint,
			file: ownedFile,
			fileSize: totalFilesize,
			resumeOffset: processedFilesize,
			expectedPeerAddress: expectedPeerAddress,
			sendTimeout: FileTransferLimits.sendTimeout,
			acceptanceTimeout: role.isSender
				? FileTransferLimits.offerAcceptanceTimeout
				: DCCTransfer.Config.defaultAcceptanceTimeout,
			bytesPerSecond: role.isSender ? FileTransferLimits.uploadBytesPerSecond : nil
		))
		beginActivity()
	}

	/** The address an inbound connection has to come from, or `""` for the first
	 to arrive.

	 A reverse offer may name the peer's internet address, and then only that
	 address is taken. A DCC connection carries no token, so without one the
	 listener takes one connection within its window and closes. A plain
	 `DCC SEND` names no address: the peer announces itself by arriving.

	 The peer's hostmask is not an answer, however literal it looks. The address
	 the server publishes is the one the peer reached *the server* from: a
	 dual-stack peer that registered over IPv6 dials out over IPv4, a privacy
	 address rotates under them, and behind NAT the server sees the gateway
	 rather than the host. */
	private var expectedPeerAddress: String {
		guard case .receiveListening = role else { return "" }
		return DCCWireFormat.pinnedPeerAddress(offered: peerEndpoint?.address)
	}
}
