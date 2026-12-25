// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** What the file-transfer list will and will not take on.

 Two limits guard it. The receiver limit counts the downloads still ahead, not
 the finished rows that stay in the list until the user clears them, and a
 download only starts where there is room for all of it. */
@MainActor
@Suite("File transfer quotas", .serialized)
struct FileTransferQuotaTests {
	private let center = FileTransferStore()

	private func receiver(
		on session: ServerSession,
		filename: String,
		filesize: UInt64 = 1024
	) throws -> FileTransfer {
		try #require(FileTransfer.receiver(
			for: session,
			center: center,
			nickname: "alice",
			address: "203.0.113.5",
			port: 1234,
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
		let model = FileTransferList()
		let transfer = try receiver(on: session, filename: "photo.jpg")
		model.add(transfer)

		transfer.enter(phase)

		#expect(model.receiverCount == 0)
	}

	@Test(arguments: [
		FileTransferPhase.stopped, .negotiating(.preparing), .negotiating(.awaitingResumeAccept),
		.negotiating(.waitingForPeer), .negotiating(.connecting), .awaitingCertificate(during: .connecting),
		.transferring,
	])
	func runningAndWaitingRowsSpendTheLimit(_ phase: FileTransferPhase) throws {
		let session = TestServerSession()
		let model = FileTransferList()
		let transfer = try receiver(on: session, filename: "photo.jpg")
		model.add(transfer)

		transfer.enter(phase)

		#expect(model.receiverCount == 1)
	}

	@Test("Unanswered offers stop at the receiver limit and clearing one admits another")
	func unansweredOffersAreBounded() throws {
		let session = TestServerSession()
		func offer(_ index: Int) -> String? {
			center.addReceiver(
				for: session, nickname: "alice", address: "203.0.113.5", port: 1234,
				filename: "offer-\(index).jpg", filesize: 1024, token: nil, peerIsKnown: false
			)
		}

		for index in 0 ..< FileTransferLimits.receiverHardLimit {
			#expect(offer(index) != nil)
		}
		#expect(offer(FileTransferLimits.receiverHardLimit) == nil)
		#expect(center.model.transfers.count == FileTransferLimits.receiverHardLimit)

		let removed = try #require(center.model.transfers.first)
		center.perform(.remove, on: [removed.uniqueIdentifier])

		#expect(offer(FileTransferLimits.receiverHardLimit + 1) != nil)
		#expect(center.model.receiverCount == FileTransferLimits.receiverHardLimit)
	}

	/// The limit bounds downloads. What this side is sending is bounded by the
	/// files the user picked, and has never counted.
	@Test("Outgoing transfers are not receivers")
	func sendersDoNotSpendTheLimit() {
		let model = FileTransferList()
		let transfer = FileTransfer(
			session: TestServerSession(), center: center, role: .sendListening, peerNickname: "alice",
			filename: "photo.jpg", totalFilesize: 1024
		)
		transfer.enter(.transferring)
		model.add(transfer)

		#expect(model.receiverCount == 0)
	}

	/** The room a new offer needs is its own size plus what the downloads
	 already running still have to write — they are all writing to the same
	 volume at the same time, so a check against one offer at a time would let
	 a hundred of them agree they each fit. */
	@Test("Outstanding bytes count towards the next offer's room")
	func outstandingBytesAreCounted() throws {
		let session = TestServerSession()
		let model = FileTransferList()
		let running = try receiver(on: session, filename: "big.iso", filesize: 1000)
		running.enter(.transferring)
		running.processedFilesize = 400
		model.add(running)

		#expect(model.pendingReceiveByteCount() == 600)

		running.enter(.complete(.received(path: "/big.iso")))

		// A finished download has already written its bytes; they are not pending.
		#expect(model.pendingReceiveByteCount() == 0)
	}

	/// A transfer that somehow reports more written than announced must not
	/// wrap the unsigned subtraction into a demand for sixteen exabytes.
	@Test("An over-long transfer reports no outstanding bytes")
	func overLongTransfersDoNotUnderflow() throws {
		let session = TestServerSession()
		let model = FileTransferList()
		let running = try receiver(on: session, filename: "big.iso", filesize: 1000)
		running.enter(.transferring)
		running.processedFilesize = 4000
		model.add(running)

		#expect(model.pendingReceiveByteCount() == 0)
	}

	@Test("Offers that claim impossible sizes add up to the largest one")
	func hugeOffersDoNotOverflow() throws {
		let session = TestServerSession()
		let model = FileTransferList()
		try model.add(receiver(on: session, filename: "first.iso", filesize: .max))
		try model.add(receiver(on: session, filename: "second.iso", filesize: .max))

		#expect(model.pendingReceiveByteCount() == .max)
	}

	@Test("Only a known peer's download starts by itself, and only a requested one at any size", arguments: [
		(FileTransferRequestBehavior.automaticallyDownload, true, false, UInt64(1024), true),
		(.automaticallyDownload, true, false, FileTransferLimits.automaticDownloadSizeLimit + 1, false),
		(.automaticallyDownload, true, true, FileTransferLimits.automaticDownloadSizeLimit + 1, true),
		(.automaticallyDownload, false, true, 1024, false),
		(.openDialog, true, true, 1024, false),
	])
	func automaticDownloads(
		behavior: FileTransferRequestBehavior, isKnown: Bool, isRequested: Bool, size: UInt64, starts: Bool
	) {
		#expect(FileTransferStore.downloadsAutomatically(
			behavior, peerIsKnown: isKnown, isRequested: isRequested, filesize: size
		) == starts)
	}

	/// The user can make room and accept it, so nothing has failed yet.
	@Test("An automatic download without room waits to be accepted, and the console says so")
	func automaticDownloadWithoutRoom() throws {
		let behavior = SettingsKeys.FileTransfers.requestReplyAction
		let previous = behavior.storedValue
		defer { behavior.storedValue = previous }
		behavior.value = .automaticallyDownload
		let store = FileTransferStore(hasRoom: { _, _ in false })
		let session = TestServerSession()
		session.markAsLoggedIn()

		let identifier = try #require(store.addReceiver(
			for: session, nickname: "alice", address: "203.0.113.5", port: 1234,
			filename: "photo.jpg", filesize: 1024, token: nil, peerIsKnown: true
		))

		let transfer = try #require(store.fileTransfer(withUniqueIdentifier: identifier))
		#expect(transfer.phase == .stopped)
		#expect(transfer.canStart)
		let console = (session.printedLines as NSArray)
			.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(console == [
			ConnectionSafetyStrings.FileTransfer.notStartedWithoutSpace(filename: "photo.jpg", sender: "alice"),
		])
	}

	/// Two offers admitted in the same window each saw the other as new and
	/// empty: neither reserved its bytes for the other, and the second one
	/// found out about the full volume on its last block.
	@Test("Unanswered offers reserve their bytes against the next offer's room")
	func unansweredOffersReserveTheirBytes() throws {
		let session = TestServerSession()
		let model = FileTransferList()

		let first = try receiver(on: session, filename: "big.iso", filesize: 1000)
		let second = try receiver(on: session, filename: "more.iso", filesize: 2000)

		model.add(first)
		model.add(second)

		#expect(first.phase == .stopped)
		#expect(model.pendingReceiveByteCount() == 3000)

		// A fresh offer's own bytes are what the caller adds beside the rest.
		#expect(model.pendingReceiveByteCount(excluding: second) == 1000)
	}

	@Test("A destination with no room refuses the offer")
	func afullVolumeRefusesTheOffer() {
		// Nothing on this machine has room for sixteen exabytes.
		#expect(FileTransferStore.destination(NSTemporaryDirectory(), hasRoomFor: UInt64.max) == false)
	}

	@Test("A destination with room accepts the offer")
	func aVolumeWithRoomAcceptsTheOffer() {
		#expect(FileTransferStore.destination(NSTemporaryDirectory(), hasRoomFor: 1024))
	}

	/** A volume that will not answer — a network mount, a path under a mount
	 point that is not there — is not evidence of being full. The transfer is
	 allowed to try and to fail the ordinary way rather than being refused on a
	 guess. */
	@Test("A destination whose volume cannot answer is not treated as full")
	func anUnanswerableDestinationIsNotTreatedAsFull() {
		let path = "/Volumes/\(UUID().uuidString)/Downloads"

		/* This is only a test of the fallback if the lookup really fails. A path
		 that happened to resolve would be measuring a volume that answered, and
		 an empty one would not reach the lookup at all. */
		#expect(throws: (any Error).self) {
			try URL(fileURLWithPath: path)
				.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
		}

		#expect(FileTransferStore.destination(path, hasRoomFor: 1024))
	}

	/// A destination the user has not chosen yet is not a full one either: there
	/// is nothing to measure until one is picked.
	@Test("A destination that was never chosen is not treated as full")
	func anUnsetDestinationIsNotTreatedAsFull() {
		#expect(FileTransferStore.destination(nil, hasRoomFor: 1024))
		#expect(FileTransferStore.destination("", hasRoomFor: 1024))
	}

	@Test("An offer of nothing needs no room")
	func anEmptyOfferNeedsNoRoom() {
		#expect(FileTransferStore.destination(nil, hasRoomFor: 0))
		#expect(FileTransferStore.destination(NSTemporaryDirectory(), hasRoomFor: 0))
	}
}
