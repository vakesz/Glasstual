// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a secure transfer keeps, what answers it accepts, and where it is while
/// the user decides about the peer.
@Suite("Secure DCC file transfer negotiation")
@MainActor
struct DCCFileTransferSecureNegotiationTests {
	private let registry = DCCFileTransferRegistry()

	private func offer(security: DCCOfferSecurity, on session: ServerSession) -> DCCFileTransfer {
		let offer = DCCFileTransfer(
			session: session, registry: registry, role: .sendReverse, peerNickname: "alice",
			filename: "file.bin", totalFilesize: 1024, security: security
		)
		offer.offerToken = "42"
		offer.enter(.negotiating(.waitingForPeer))
		registry.add(offer)
		return offer
	}

	@Test("A reverse offer is only answered by a reply of its own kind", arguments: [
		(DCCOfferSecurity.secure, DCCOfferSecurity.plain, false),
		(.plain, .secure, false),
		(.secure, .secure, true),
		(.plain, .plain, true),
	])
	func replyMustMatchKind(offered: DCCOfferSecurity, replied: DCCOfferSecurity, accepted: Bool) {
		let session = TestServerSession()
		let transfer = offer(security: offered, on: session)

		#expect(registry.acceptSentOffer(
			token: "42",
			file: DCCOfferKey(peer: DCCTransferPeer(nickname: "alice", on: session), filename: "file.bin"),
			filesize: 1024, security: replied,
			endpoint: DCCPeerEndpoint(address: "203.0.113.9", port: 5000)
		) == accepted)
		#expect(transfer.security == offered)
		transfer.prepareForPermanentDestruction()
	}

	@Test("A secure offer is listed as a secure receiver")
	func secureReceiver() throws {
		let session = TestServerSession()
		let transfer = try #require(registry.addReceiver(
			for: session, nickname: "alice", endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: "file.bin", filesize: 1024, token: nil, security: .secure, origin: .offer
		))

		#expect(transfer.security == .secure)
		transfer.prepareForPermanentDestruction()
	}

	@Test("Waiting for a certificate decision is negotiating")
	func waitingStatus() {
		let phase = FileTransferPhase.awaitingCertificate(during: .connecting)

		#expect(phase.isNegotiating)
		#expect(phase.isRunning)
		#expect(phase.canStart == false)
	}

	@Test("A row goes back to what it said once the decision is made")
	func awaitingDecisionRestores() {
		let transfer = offer(security: .secure, on: TestServerSession())

		transfer.noteAwaitingCertificateDecision(true)
		#expect(transfer.phase == .awaitingCertificate(during: .waitingForPeer))
		transfer.noteAwaitingCertificateDecision(false)

		#expect(transfer.phase == .negotiating(.waitingForPeer))
		transfer.prepareForPermanentDestruction()
	}

	@Test("A transfer that is not negotiating is not marked as waiting")
	func awaitingDecisionNeedsNegotiation() {
		let transfer = offer(security: .secure, on: TestServerSession())
		transfer.enter(.stopped)

		transfer.noteAwaitingCertificateDecision(true)

		#expect(transfer.phase == .stopped)
		transfer.prepareForPermanentDestruction()
	}
}
