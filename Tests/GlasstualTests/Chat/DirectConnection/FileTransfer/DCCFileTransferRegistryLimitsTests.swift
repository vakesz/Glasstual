// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** What the registry counts against the next download: the ones still ahead,
 not the finished ones that stay listed until the user clears them. */
@MainActor
@Suite("DCC file transfer registry limits")
struct DCCFileTransferRegistryLimitsTests {
	private let registry = DCCFileTransferRegistry()

	private func receiver(
		on session: ServerSession,
		filename: String,
		filesize: UInt64 = 1024
	) throws -> DCCFileTransfer {
		try #require(DCCFileTransfer.receiver(
			for: session,
			registry: registry,
			nickname: "alice",
			endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: filename,
			filesize: filesize,
			token: nil
		))
	}

	/// A finished download is a row the user has yet to clear, not a download.
	@Test(arguments: [
		FileTransferPhase.complete(.received(path: "/photo.jpg")), .failed(.transport(.stalled), retry: .resume),
	])
	func finishedRowsDoNotSpendTheLimit(_ phase: FileTransferPhase) throws {
		let session = TestServerSession()
		let transfer = try receiver(on: session, filename: "photo.jpg")
		registry.add(transfer)

		transfer.enter(phase)

		#expect(registry.receiverCount == 0)
	}

	@Test(arguments: [
		FileTransferPhase.stopped, .negotiating(.preparing), .negotiating(.awaitingResumeAccept),
		.negotiating(.waitingForPeer), .negotiating(.connecting), .awaitingCertificate(during: .connecting),
		.transferring,
	])
	func runningAndWaitingRowsSpendTheLimit(_ phase: FileTransferPhase) throws {
		let session = TestServerSession()
		let transfer = try receiver(on: session, filename: "photo.jpg")
		registry.add(transfer)

		transfer.enter(phase)

		#expect(registry.receiverCount == 1)
	}

	/// The limit bounds downloads. What this side is sending is bounded by the
	/// files the user picked, and has never counted.
	@Test("Outgoing transfers are not receivers")
	func sendersDoNotSpendTheLimit() {
		let transfer = DCCFileTransfer(
			session: TestServerSession(), registry: registry, role: .sendListening, peerNickname: "alice",
			filename: "photo.jpg", totalFilesize: 1024
		)
		transfer.enter(.transferring)
		registry.add(transfer)

		#expect(registry.receiverCount == 0)
	}

	/** The room a new offer needs is its own size plus what the downloads
	 already running still have to write — they are all writing to the same
	 volume at the same time, so a check against one offer at a time would let
	 a hundred of them agree they each fit. */
	@Test("Outstanding bytes count towards the next offer's room")
	func outstandingBytesAreCounted() throws {
		let session = TestServerSession()
		let running = try receiver(on: session, filename: "big.iso", filesize: 1000)
		running.enter(.transferring)
		running.processedFilesize = 400
		registry.add(running)

		#expect(registry.pendingReceiveByteCount() == 600)

		running.enter(.complete(.received(path: "/big.iso")))

		// A finished download has already written its bytes; they are not pending.
		#expect(registry.pendingReceiveByteCount() == 0)
	}

	/// A transfer that somehow reports more written than announced must not
	/// wrap the unsigned subtraction into a demand for sixteen exabytes.
	@Test("An over-long transfer reports no outstanding bytes")
	func overLongTransfersDoNotUnderflow() throws {
		let session = TestServerSession()
		let running = try receiver(on: session, filename: "big.iso", filesize: 1000)
		running.enter(.transferring)
		running.processedFilesize = 4000
		registry.add(running)

		#expect(registry.pendingReceiveByteCount() == 0)
	}

	@Test("Offers that claim impossible sizes add up to the largest one")
	func hugeOffersDoNotOverflow() throws {
		let session = TestServerSession()
		try registry.add(receiver(on: session, filename: "first.iso", filesize: .max))
		try registry.add(receiver(on: session, filename: "second.iso", filesize: .max))

		#expect(registry.pendingReceiveByteCount() == .max)
	}

	/// An offer still waiting for an answer may get one, so its bytes are spoken
	/// for: otherwise the second download finds the volume full on its last block.
	@Test("Unanswered offers reserve their bytes against the next offer's room")
	func unansweredOffersReserveTheirBytes() throws {
		let session = TestServerSession()

		let first = try receiver(on: session, filename: "big.iso", filesize: 1000)
		let second = try receiver(on: session, filename: "more.iso", filesize: 2000)

		registry.add(first)
		registry.add(second)

		#expect(first.phase == .stopped)
		#expect(registry.pendingReceiveByteCount() == 3000)

		// A fresh offer's own bytes are what the caller adds beside the rest.
		#expect(registry.pendingReceiveByteCount(excluding: second) == 1000)
	}
}
