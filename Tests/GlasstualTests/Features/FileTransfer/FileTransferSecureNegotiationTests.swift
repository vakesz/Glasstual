// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a secure transfer keeps, what answers it accepts, and how it reads
/// while the user decides about the peer and once it has failed.
@Suite("Secure file transfer negotiation")
@MainActor
struct FileTransferSecureNegotiationTests {
	private let center = FileTransferStore()

	private func offer(security: DCCOfferSecurity, on session: ServerSession) -> FileTransfer {
		let offer = FileTransfer(
			session: session, center: center, role: .sendReverse, peerNickname: "alice",
			filename: "file.bin", totalFilesize: 1024, security: security
		)
		offer.offerToken = "42"
		offer.enter(.negotiating(.waitingForPeer))
		center.model.add(offer)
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

		#expect(center.sentOfferAccepted(
			withToken: "42", on: session, peerNickname: "alice", filename: "file.bin",
			address: "203.0.113.9", port: 5000, filesize: 1024, security: replied
		) == accepted)
		#expect(transfer.security == offered)
		transfer.prepareForPermanentDestruction()
	}

	@Test("A secure offer is listed as a secure receiver")
	func secureReceiver() throws {
		let session = TestServerSession()
		let identifier = try #require(center.addReceiver(
			for: session, nickname: "alice", address: "203.0.113.5", port: 1234,
			filename: "file.bin", filesize: 1024, token: nil, security: .secure, peerIsKnown: false
		))

		let transfer = try #require(center.fileTransfer(withUniqueIdentifier: identifier))
		#expect(transfer.security == .secure)
		transfer.prepareForPermanentDestruction()
	}

	@Test("Waiting for a certificate decision is negotiating, and the row says whose")
	func waitingStatus() {
		let phase = FileTransferPhase.awaitingCertificate(during: .connecting)

		#expect(phase.isNegotiating)
		#expect(phase.isRunning)
		#expect(phase.canStart == false)
		#expect(phase.notice(role: .receiveDialing, peerNickname: "alice")
			== String(localized: .FileTransfer.waitingForCertificateDecision("alice")))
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

	@Test("Each secure failure has the wording it has for a direct chat", arguments: [
		DCCTransferError.peerCertificateRejected, .peerCertificateRequired, .weakPeerCertificate,
		.tlsHandshakeFailed("bad record"), .identityUnavailable,
	])
	func secureFailures(error: DCCTransferError) throws {
		let expected = try #require(ConnectionSafetyStrings.SecureDCC.message(for: error, peer: "alice"))
		#expect(FileTransferFailure.transport(error).message(peerNickname: "alice") == expected)
		#expect(DirectChatPolicy.closedNotice(peer: "alice", error: error) == expected)
	}

	@Test("A failure any connection can have has no secure wording")
	func plainFailureHasNoSecureWording() {
		#expect(ConnectionSafetyStrings.SecureDCC.message(for: .closedByPeer, peer: "alice") == nil)
	}
}
