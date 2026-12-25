// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Two networks share one registry, so a `DCC` line has to reach the transfer
/// of its own network and sender, and is called invalid otherwise.
@MainActor
@Suite("DCC transfer request routing")
struct ServerSessionDCCTransferRequestTests {
	private let fixture = ChatEnvironmentFixture()

	private var registry: DCCFileTransferRegistry {
		fixture.environment.services.fileTransfers
	}

	private func makeSession() -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "me"], nicknamePassword: nil, fixture: fixture)
		session.userNickname = "me"
		session.markAsLoggedIn()
		session.forwardsProcessedMessages = true
		return session
	}

	private func receive(_ text: String, from sender: String = "alice", on session: TestServerSession) throws {
		try session.processIncomingMessage(#require(Message(
			line: ":\(sender)!a@example.test PRIVMSG me :\u{01}DCC \(text)\u{01}", on: session
		)))
	}

	private func invalidRequests(from sender: String = "alice", on session: TestServerSession) -> Int {
		let notice = String(localized: .IRC.glasstualHasReceivedADccRequest(sender))
		return session.printedLines.count { ($0 as? [String: Any])?["messageBody"] as? String == notice }
	}

	/// Lists a transfer of 1024 bytes with alice.
	private func add(
		_ role: FileTransferRole, in phase: FileTransferPhase, on session: ServerSession
	) -> DCCFileTransfer {
		let transfer = DCCFileTransfer(
			session: session, registry: registry, role: role, peerNickname: "alice",
			filename: "photo.jpg", totalFilesize: 1024
		)
		transfer.offerToken = role == .sendReverse ? "42" : nil
		transfer.advertisedPort = role == .sendListening ? 5000 : nil
		transfer.peerEndpoint = role == .receiveDialing ? DCCPeerEndpoint(address: "93.123.215.98", port: 5000) : nil
		transfer.processedFilesize = role.isSender ? 0 : 512
		transfer.enter(phase)
		registry.add(transfer)
		return transfer
	}

	/// The registry keeps its transfers, and they keep their session.
	private func clear() {
		let transfers = registry.transfers
		transfers.forEach { $0.prepareForPermanentDestruction() }
		registry.remove(transfers)
	}

	@Test("A request reaches the transfer of its own network, sender, port and token only", arguments: [
		(FileTransferRole.sendReverse, FileTransferPhase.Step.waitingForPeer,
		 "SEND photo.jpg 1568397154 5000 1024 42", "SEND photo.jpg 1568397154 5000 1024 43"),
		(.sendReverse, .waitingForPeer, "RESUME photo.jpg 0 512 42", "RESUME photo.jpg 0 512 43"),
		(.sendListening, .waitingForPeer, "RESUME photo.jpg 5000 512", "RESUME photo.jpg 5001 512"),
		(.receiveDialing, .awaitingResumeAccept, "ACCEPT photo.jpg 5000 512", "ACCEPT photo.jpg 5001 512"),
		(.receiveListening(token: "42"), .awaitingResumeAccept, "ACCEPT photo.jpg 0 512 42", "ACCEPT photo.jpg 0 512 43"),
	])
	func requestsStayWithTheirTransfer(
		role: FileTransferRole, step: FileTransferPhase.Step, request: String, misnamed: String
	) throws {
		let session = makeSession()
		let otherNetwork = makeSession()
		let transfer = add(role, in: .negotiating(step), on: session)
		defer { clear() }

		try receive(request, on: otherNetwork)
		try receive(request, from: "mallory", on: session)
		try receive(misnamed, on: session)

		#expect(invalidRequests(on: otherNetwork) == 1)
		#expect(invalidRequests(from: "mallory", on: session) == 1)
		#expect(invalidRequests(on: session) == 1)
		#expect(transfer.phase == .negotiating(step))
		#expect(transfer.negotiation.negotiationTask == nil)

		try receive(request, on: session)

		#expect(invalidRequests(on: session) == 1)
		#expect(transfer.phase != .negotiating(step) || transfer.negotiation.negotiationTask != nil)
	}

	/// Ours is the offer that asked, so another offer under its token is not an
	/// answer. The same token from anyone else is an offer like any other.
	@Test("A passive offer reusing the token of ours is refused from the person ours is for only")
	func passiveOfferReusingAToken() throws {
		let session = makeSession()
		let otherNetwork = makeSession()
		let offer = add(.sendReverse, in: .negotiating(.waitingForPeer), on: session)
		defer { clear() }

		try receive("SEND photo.jpg 1568397154 0 1024 42", on: session)
		try receive("SEND photo.jpg 1568397154 0 1024 42", from: "bob", on: session)
		try receive("SEND photo.jpg 1568397154 0 1024 42", on: otherNetwork)

		#expect(invalidRequests(on: session) == 1)
		#expect(invalidRequests(from: "bob", on: session) == 0)
		#expect(invalidRequests(on: otherNetwork) == 0)
		#expect(offer.phase == .negotiating(.waitingForPeer))
	}
}
