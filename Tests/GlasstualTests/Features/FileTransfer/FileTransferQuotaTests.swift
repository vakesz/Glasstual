// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** What the file-transfer list will and will not take on: only so many
 unanswered offers, and an automatic download only where there is room for all
 of it. */
@MainActor
@Suite("File transfer quotas", .serialized)
struct FileTransferQuotaTests {
	private let registry: DCCFileTransferRegistry
	private let center: FileTransferStore

	init() {
		registry = DCCFileTransferRegistry()
		center = FileTransferStore(registry: registry)
	}

	@Test("Unanswered offers stop at the receiver limit and clearing one admits another")
	func unansweredOffersAreBounded() throws {
		let session = TestServerSession()
		func offer(_ index: Int) -> String? {
			center.addReceiver(
				for: session, nickname: "alice", endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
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
		#expect(registry.receiverCount == FileTransferLimits.receiverHardLimit)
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
		let store = FileTransferStore(registry: registry, hasRoom: { _, _ in false })
		let session = TestServerSession()
		session.markAsLoggedIn()

		let identifier = try #require(store.addReceiver(
			for: session, nickname: "alice", endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: "photo.jpg", filesize: 1024, token: nil, peerIsKnown: true
		))

		let transfer = try #require(registry.transfer(withUniqueIdentifier: identifier))
		#expect(transfer.phase == .stopped)
		#expect(transfer.canStart)
		let console = (session.printedLines as NSArray)
			.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(console == [
			ConnectionSafetyStrings.FileTransfer.notStartedWithoutSpace(filename: "photo.jpg", sender: "alice"),
		])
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
}
