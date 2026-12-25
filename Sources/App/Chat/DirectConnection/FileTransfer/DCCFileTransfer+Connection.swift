// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

/*  How the two ends of one transfer reach each other, and what happens once
 they have.

 A transfer that listens has to find a port, ask the router to forward it and
 work out which address to announce before it can be offered at all; one that
 dials has none of that to do. Either way the bytes themselves belong to a
 ``DCCTransfer`` actor, and what it reports is turned back here, on the main
 actor, into the phase the row reads — so nothing it says crosses isolation
 twice. */

// MARK: - Telling the peer where to connect

extension DCCFileTransfer {
	/// Names the listening port to the peer, once it is known how the peer can
	/// reach it.
	func listeningServerDidStart(on port: UInt16) {
		guard phase == .negotiating(.preparing), let addresses else {
			assertionFailure("Listener started in an invalid transfer state")
			return
		}

		let run = negotiation.runID
		let advertisement = DCCPortAdvertisement(port: port, addresses: addresses)
		negotiation.advertisement = advertisement
		negotiation.offerTask = Task { [weak self] in
			let endpoint = await advertisement.endpoint()
			guard let self, isCurrent(run), phase == .negotiating(.preparing) else { return }
			guard let endpoint else {
				close(with: .sourceIPAddressUnknown)
				return
			}
			/* The router picks the public port, and it need not be the one asked
			 for. The peer's RESUME echoes the port the offer names, so that is the
			 one this transfer is known by from here on. */
			advertisedPort = endpoint.port
			enter(.negotiating(.waitingForPeer))
			sendOffer(address: endpoint.address, port: endpoint.port)
		}
	}

	/// Offers the file with a token and no port, for a peer that opens one
	/// itself.
	func offerInReverse() {
		enter(.negotiating(.preparing))
		let run = negotiation.runID
		let addresses = addresses
		negotiation.offerTask = Task { [weak self] in
			let address = await addresses?.address()
			guard let self, isCurrent(run), phase == .negotiating(.preparing) else { return }
			guard let address else {
				close(with: .sourceIPAddressUnknown)
				return
			}
			/* Offering a reverse DCC without a token is a malformed request rather
			 than a transfer the peer can complete. */
			guard let token = unusedToken() else {
				DirectConnectionLog.transfer.error("Could not mint a reverse DCC transfer token")
				close(with: .transport(.badParameter))
				return
			}
			offerToken = token
			enter(.negotiating(.waitingForPeer))
			sendOffer(address: address, port: 0)
			startOfferTimeout()
		}
	}

	private var addresses: DCCAddressResolver? {
		session?.environment.services.dccAddresses
	}

	/** Sends the offer, or the answer to a reverse one.

	 A plain `DCC SEND` has no token to carry: the receiver dials the port and
	 nothing in that connection says who it is, so the listener takes one
	 connection within a bounded window and closes. */
	func sendOffer(address: String, port: UInt16) {
		session?.directConnections.sendFile(
			peerNickname,
			address: address,
			port: port,
			filename: wireFilename,
			filesize: totalFilesize,
			token: token,
			security: security
		)
	}

	/// Gives up on a reverse offer the peer never answers. Its row would
	/// otherwise say that it is waiting for good.
	private func startOfferTimeout() {
		let run = negotiation.runID
		negotiation.offerTimeout = Task { [weak self] in
			do { try await Task.sleep(for: FileTransferLimits.reverseOfferTimeout) } catch { return }
			guard let self, isCurrent(run), phase == .negotiating(.waitingForPeer) else { return }
			close(with: .transport(.connectTimeout))
		}
	}

	/// Mints the token that identifies a reverse offer.
	///
	/// The token is the only thing tying the peer's answer to this offer, so it
	/// is drawn from the system CSPRNG over the full 64-bit range, which a third
	/// party cannot enumerate while the offer stands.
	private func unusedToken() -> String? {
		for _ in 0 ..< 300 {
			let candidate = String(UInt64.random(in: 1 ... UInt64.max))
			if registry?.isTokenInUse(candidate) != true {
				return candidate
			}
		}
		return nil
	}

	/// Dials the port a peer opened for this side's reverse offer.
	func didReceiveSendRequest(_ endpoint: DCCPeerEndpoint) {
		guard role == .sendReverse, phase == .negotiating(.waitingForPeer) else { return }
		peerEndpoint = endpoint
		enter(.negotiating(.connecting))
		let resuming = negotiation.negotiationTask
		let run = negotiation.runID
		Task { [weak self] in
			await resuming?.value
			guard let self, isCurrent(run), phase == .negotiating(.connecting) else { return }
			beginRun()
			connectToPeer()
		}
	}
}

// MARK: - Following the transfer actor

extension DCCFileTransfer {
	/// Hands the transfer to a ``DCCTransfer`` actor and follows it.
	///
	/// Every event arrives back here on the main actor, which is where the
	/// phase, the progress and the window all live, so nothing the actor
	/// reports has to cross isolation a second time.
	func startTransfer(with config: DCCTransfer.Config) {
		guard security == .plain else {
			startSecureTransfer(with: config)
			return
		}

		let transfer = DCCTransfer(config: config)
		negotiation.transfer = transfer

		let stopping = stopTask

		negotiation.transferEvents = Task { [weak self] in
			await stopping?.value
			guard Task.isCancelled == false else { await transfer.cancel(); return }
			await transfer.start()

			for await event in transfer.events {
				guard Task.isCancelled == false else { return }
				self?.transferDidReport(event, from: transfer)
			}
		}
	}

	/** Starts a transfer over TLS once this network's identity is loaded.

	 The identity comes out of the keychain, off the main actor; until it is
	 here nothing is opened, and a transfer stopped meanwhile opens nothing. A
	 secure transfer that cannot load it fails rather than falling back to
	 plain. */
	private func startSecureTransfer(with config: DCCTransfer.Config) {
		guard let session else {
			close(with: .notConnectedToIRC)
			return
		}
		let run = negotiation.runID
		let stopping = stopTask
		let context = peerContext(for: run)

		negotiation.transferEvents = Task { [weak self] in
			await stopping?.value
			let identity: DCCLocalIdentity
			do {
				identity = try await session.directConnections.questions.localIdentity()
			} catch {
				DirectConnectionLog.transfer.error(
					"Could not load the identity for a secure transfer: \(error.localizedDescription, privacy: .public)"
				)
				guard let self, isCurrent(run) else { return }
				transferDidFail(with: .identityUnavailable)
				return
			}
			guard let self, isCurrent(run) else { return }

			var secured = config
			secured.security = .tls(
				session.directConnections.questions.tlsConfiguration(identity: identity, context: context)
			)
			let transfer = DCCTransfer(config: secured)
			negotiation.transfer = transfer
			await transfer.start()

			for await event in transfer.events {
				guard Task.isCancelled == false else { return }
				transferDidReport(event, from: transfer)
			}
		}
	}

	/// Who the verifier asks about, for as long as `run` is this transfer's.
	private func peerContext(for run: UUID) -> DCCPeerContext {
		DCCPeerContext(
			nickname: { [weak self] in self?.peerNickname ?? "" },
			isCurrent: { [weak self] in self?.negotiation.runID == run },
			awaitingDecision: { [weak self] waiting in
				guard let self, negotiation.runID == run else { return }
				noteAwaitingCertificateDecision(waiting)
			},
			outgoingFilename: role.isSender ? filename : nil
		)
	}

	/// Shows that the handshake waits for the user, and what the row said
	/// before once they have answered.
	func noteAwaitingCertificateDecision(_ waiting: Bool) {
		switch (phase, waiting) {
		case let (.negotiating(step), true):
			enter(.awaitingCertificate(during: step))
		case let (.awaitingCertificate(during: step), false):
			enter(.negotiating(step))
		default:
			break
		}
	}

	/// Stops the running transfer, if there is one.
	func stopTransfer() {
		negotiation.runID = UUID()
		negotiation.transferEvents?.cancel()
		negotiation.transferEvents = nil

		guard let transfer = negotiation.transfer else {
			return
		}

		negotiation.transfer = nil
		enqueueStop { await transfer.cancel() }
	}

	func transferDidReport(_ event: DCCTransferEvent, from transfer: DCCTransfer) {
		guard negotiation.transfer === transfer else { return }
		switch event {
		case let .listening(port):
			listeningServerDidStart(on: port)
		case let .connected(secureSession):
			self.secureSession = secureSession
			enter(.transferring)
		case let .progress(processedBytes):
			transferDidProgress(to: processedBytes)
		case let .finished(completion):
			if case let .received(path) = completion {
				filename = (path as NSString).lastPathComponent
				quarantineReceivedFile(at: path)
			}
			enter(.complete(completion))
			close()
		case let .failed(error):
			transferDidFail(with: error)
		}
	}

	/// Marks the file at `path` as a download, inside the access the user
	/// granted to the folder it is in. It runs when the file is reserved, so
	/// partial and failed transfers are marked too, and again on completion.
	/// A mark that cannot be written does not fail the transfer, but the
	/// session's console says that macOS will not check the file when it is
	/// opened.
	func quarantineReceivedFile(at path: String) {
		let url = URL(fileURLWithPath: path)
		let file = FileTransferLocalFile(url: url, accessURL: fileAccessURL ?? url)
		guard file.withAccess(DCCQuarantine.apply) == false else { return }
		session?.printDebugInformation(toConsole: ConnectionSafetyStrings.FileTransfer.notQuarantined(filename: filename))
	}

	private func transferDidProgress(to processedBytes: UInt64) {
		/* `currentRecord` is the byte count the maintenance timer turns into a
		 transfer rate once a second, so it takes the delta, not the total. */
		if processedBytes > processedFilesize {
			currentRecord += processedBytes - processedFilesize
		}

		processedFilesize = processedBytes
	}

	func transferDidFail(with error: DCCTransferError) {
		guard phase.isFinished == false else {
			return
		}

		DirectConnectionLog.transfer.error("DCC transfer failed: \(String(describing: error), privacy: .public)")
		close(with: .transport(error))
	}
}
