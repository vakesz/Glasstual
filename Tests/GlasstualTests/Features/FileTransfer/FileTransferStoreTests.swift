@testable import Glasstual
import SwiftUI
import Testing

/// The dialog used to split its state between an `NSArrayController`, a table
/// data source and the transfer controllers' weak references to AppKit cells.
/// The SwiftUI list now projects one observable model instead.
@Suite("File transfer dialog")
@MainActor
struct FileTransferStoreTests {
	private let center = FileTransferStore()

	private struct Transfer: Equatable {
		let name: String
		let isSender: Bool
	}

	private let sending = Transfer(name: "outgoing", isSender: true)
	private let receiving = Transfer(name: "incoming", isSender: false)
	private let alsoSending = Transfer(name: "outgoing-2", isSender: true)

	private var everything: [Transfer] {
		[sending, receiving, alsoSending]
	}

	// MARK: - Which transfers the toolbar shows

	@Test("Every transfer is shown when nothing is filtered out")
	func allShowsEverything() {
		#expect(
			FileTransferDirectionFilter.all.transfers(in: everything, isSender: \.isSender)
				== everything
		)
	}

	@Test("Sending shows only the transfers this side is sending")
	func sendingShowsOnlySenders() {
		#expect(
			FileTransferDirectionFilter.sending.transfers(in: everything, isSender: \.isSender)
				== [sending, alsoSending]
		)
	}

	@Test("Receiving shows only the transfers this side is receiving")
	func receivingShowsOnlyReceivers() {
		#expect(
			FileTransferDirectionFilter.receiving.transfers(in: everything, isSender: \.isSender)
				== [receiving]
		)
	}

	// MARK: - Real transfers

	@Test("The filter reads the direction off a real transfer")
	func filterReadsRealTransfers() throws {
		let session = TestServerSession()
		let incoming = try transfer(on: session, filename: "photo.jpg")
		let outgoing = sender(on: session, filename: "notes.txt")

		let all = [incoming, outgoing]

		#expect(
			FileTransferDirectionFilter.sending.transfers(in: all, isSender: \.role.isSender)
				.map(\.uniqueIdentifier) == [outgoing.uniqueIdentifier]
		)
		#expect(
			FileTransferDirectionFilter.receiving.transfers(in: all, isSender: \.role.isSender)
				.map(\.uniqueIdentifier) == [incoming.uniqueIdentifier]
		)
	}

	@Test("Each transfer carries a distinct identity for the table to diff on")
	func transfersHaveDistinctIdentifiers() throws {
		let session = TestServerSession()
		let first = try transfer(on: session, filename: "photo.jpg")
		let second = try transfer(on: session, filename: "photo.jpg")

		#expect(first.uniqueIdentifier.isEmpty == false)
		#expect(first.uniqueIdentifier != second.uniqueIdentifier)
	}

	@Test("Removing transfers by identity keeps the order of the rest")
	func removingByIdentityKeepsOrder() throws {
		let session = TestServerSession()
		let first = try transfer(on: session, filename: "one.jpg")
		let second = try transfer(on: session, filename: "two.jpg")
		let third = try transfer(on: session, filename: "three.jpg")

		let model = FileTransferList()
		model.add(first)
		model.add(second)
		model.add(third)

		/* `add` puts the newest transfer first, which is the order the list
		 shows; removal has to leave the rest of that order alone. */
		#expect(model.transfers.map(\.uniqueIdentifier) == [third, second, first].map(\.uniqueIdentifier))

		model.remove([second])

		#expect(model.transfers.map(\.uniqueIdentifier) == [third, first].map(\.uniqueIdentifier))
		#expect(model.visibleTransfers.map(\.uniqueIdentifier) == [third, first].map(\.uniqueIdentifier))
	}

	@Test("The model owns newest-first ordering, filtering, and selection")
	func modelOwnsListState() throws {
		let session = TestServerSession()
		let incoming = try transfer(on: session, filename: "incoming.jpg")
		let outgoing = sender(on: session, filename: "outgoing.jpg")

		let model = FileTransferList()
		model.add(incoming)
		model.add(outgoing)
		#expect(
			model.visibleTransfers.map(\.uniqueIdentifier)
				== [outgoing.uniqueIdentifier, incoming.uniqueIdentifier]
		)

		model.selection = [incoming.uniqueIdentifier, outgoing.uniqueIdentifier]
		model.filter = .receiving
		#expect(model.visibleTransfers.map(\.uniqueIdentifier) == [incoming.uniqueIdentifier])
		#expect(model.selection == [incoming.uniqueIdentifier])

		model.remove([incoming])
		#expect(model.visibleTransfers.isEmpty)
		#expect(model.selection.isEmpty)
	}

	@Test("Rows project transfer state without retaining a view")
	func rowPresentationIsAValueSnapshot() throws {
		let session = TestServerSession()
		let transfer = try transfer(on: session, filename: "archive.zip")

		let presentation = FileTransferRowPresentation(transfer: transfer)

		#expect(presentation.filename == "archive.zip")
		#expect(presentation.totalSize.isEmpty == false)
		#expect(presentation.status.isEmpty == false)
		#expect(presentation.progress == .hidden)
	}

	@Test("Each phase is idle, running or finished, and only an idle or failed one starts")
	func phasePredicates() {
		let failed = FileTransferPhase.failed(.transport(.stalled), retry: .restart)
		let complete = FileTransferPhase.complete(.acknowledged)
		let negotiating: [FileTransferPhase] = [.negotiating(.preparing), .awaitingCertificate(during: .connecting)]
		let phases = [.stopped, .transferring, failed, complete] + negotiating

		#expect(phases.filter(\.isActive) == [.transferring])
		#expect(phases.filter(\.isNegotiating) == negotiating)
		#expect(phases.filter(\.isRunning) == [.transferring] + negotiating)
		#expect(phases.filter(\.isFinished) == [failed, complete])
		#expect(phases.filter(\.canStart) == [.stopped, failed])
	}

	@Test("The start button says what starting the selection would actually do")
	func startActionTitleFollowsTheSelection() throws {
		let session = TestServerSession()
		let offered = try transfer(on: session, filename: "offered.jpg")
		let failed = try transfer(on: session, filename: "failed.jpg")
		failed.enter(.failed(.transport(.stalled), retry: .resume))
		let model = FileTransferList()
		model.add(offered)
		model.add(failed)

		#expect(model.startActionTitle(for: [offered.uniqueIdentifier]) == String(localized: .FileTransfer.acceptTransfer))
		#expect(model.startActionTitle(for: [failed.uniqueIdentifier]) == String(localized: .FileTransfer.retryTransfer))
		/* Two rows that would do different things share the generic verb. */
		#expect(
			model.startActionTitle(for: [offered.uniqueIdentifier, failed.uniqueIdentifier])
				== String(localized: .FileTransfer.startTransfer)
		)
		/* An outgoing offer is started, never "accepted". */
		let outgoing = sender(on: session, filename: "outgoing.jpg")
		model.add(outgoing)
		#expect(model.startActionTitle(for: [outgoing.uniqueIdentifier]) == String(localized: .FileTransfer.startTransfer))
	}

	private func sender(on session: ServerSession, filename: String) -> FileTransfer {
		FileTransfer(
			session: session, center: center, role: .sendListening, peerNickname: "alice",
			filename: filename, totalFilesize: 1024
		)
	}

	private func transfer(
		on session: ServerSession,
		filename: String
	) throws -> FileTransfer {
		try #require(FileTransfer.receiver(
			for: session,
			center: center,
			nickname: "alice",
			address: "203.0.113.5",
			port: 1234,
			filename: filename,
			filesize: 1024,
			token: nil
		))
	}
}
