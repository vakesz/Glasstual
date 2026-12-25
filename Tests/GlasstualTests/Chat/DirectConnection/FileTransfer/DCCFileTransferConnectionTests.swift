// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// How a transfer tells its peer where to connect, and who may.
@MainActor
@Suite("DCC file transfer connection", .serialized)
struct DCCFileTransferConnectionTests {
	/// Held for the test because a transfer's reference to its registry is weak.
	private let registry = DCCFileTransferRegistry()

	@Test("An offer fails when this Mac's address cannot be found", .timeLimit(.minutes(1)))
	func addressLookupFailure() async throws {
		let sender = reverseSender(on: TestServerSession())
		sender.openTransfer()
		let offer = try #require(sender.negotiation.offerTask)
		await offer.value
		#expect(sender.phase == .failed(.sourceIPAddressUnknown, retry: .resume))
		sender.prepareForPermanentDestruction()
	}

	/// The offer that stands is the one the peer can answer, so the token is new
	/// each time and the port stays zero.
	@Test("A reverse offer names an address, a fresh token and no port", .timeLimit(.minutes(1)))
	func reverseOffer() async throws {
		let session = addressedSession()
		let sender = reverseSender(on: session)

		sender.openTransfer()
		let offer = try #require(sender.negotiation.offerTask)
		await offer.value

		#expect(sender.phase == .negotiating(.waitingForPeer))
		let token = try #require(sender.token)
		#expect(session.sentLines.compactMap { $0 as? String }
			== ["PRIVMSG alice :\u{1}DCC SEND file.bin 1572395042 0 2048 \(token)\u{1}"])
		sender.prepareForPermanentDestruction()
	}

	/// A session whose offers name 93.184.216.34.
	private func addressedSession() -> TestServerSession {
		let fixture = ChatEnvironmentFixture(dccAddresses: DCCAddressResolver(
			settings: { .init(method: .manual, manualAddress: "93.184.216.34") }, source: { nil }
		))
		return TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
	}

	/** Some clients put 199 or another placeholder where the address of a
	 reverse offer goes, and then the peer can come from anywhere. An internet
	 address is one the peer has to come from. */
	@Test("A reverse offer only holds the peer to an address that can be one", .timeLimit(.minutes(1)), arguments: [
		("0.0.0.199", true), ("93.184.216.34", false),
	])
	func reverseOfferAddress(offered: String, completes: Bool) async throws {
		let directory = try TransferFixture.makeDirectory()
		defer { TransferFixture.remove(directory) }
		let session = addressedSession()
		session.markAsLoggedIn()
		let payload = TransferFixture.payload(byteCount: 1027)
		let source = directory.appendingPathComponent("source")
		try payload.write(to: source)
		let receiver = try #require(DCCFileTransfer.receiver(
			for: session, registry: registry, nickname: "alice", endpoint: DCCPeerEndpoint(address: offered, port: 0),
			filename: "file.bin", filesize: UInt64(payload.count), token: "42"
		))
		receiver.open(withPath: directory.path)
		try await Eventually.until("the receiver to listen") { receiver.negotiation.advertisement != nil }
		let port = try #require(receiver.negotiation.advertisement?.port)
		let events = try #require(receiver.negotiation.transferEvents)
		let sender = try DCCTransfer(config: TransferFixture.diallingSender(
			port: port, file: TransferFixture.source(source), fileSize: UInt64(payload.count)
		))
		let sent = TransferFixture.collectEvents(from: sender)
		await sender.start()

		if completes {
			await events.value
			#expect(receiver.phase.isComplete)
			#expect(try Data(contentsOf: directory.appendingPathComponent("file.bin")) == payload)
		} else {
			// Closed on without a word, which is all a stranger is told.
			#expect(await sent.value.last.flatMap(TransferFixture.completion) != .acknowledged)
			#expect(receiver.phase.isNegotiating)
			#expect(try await #require(receiver.ownedFile).size() == 0)
		}
		await sender.cancel()
		receiver.prepareForPermanentDestruction()
		await receiver.stopTask?.value
	}

	private func reverseSender(on session: ServerSession) -> DCCFileTransfer {
		DCCFileTransfer(
			session: session, registry: registry, role: .sendReverse, peerNickname: "alice",
			filename: "file.bin", totalFilesize: 2048
		)
	}
}
