@testable import Glasstual
import SwiftUI
import Testing

/// The dialog used to split its state between an `NSArrayController`, a table
/// data source and the transfer controllers' weak references to AppKit cells.
/// The SwiftUI list now projects one observable model instead.
@Suite("File transfer dialog")
@MainActor
struct FileTransferStoreTests {
	private let registry: DCCFileTransferRegistry
	private let center: FileTransferStore

	init() {
		registry = DCCFileTransferRegistry()
		center = FileTransferStore(registry: registry)
	}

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

	@Test("Removing transfers by identity keeps the order of the rest")
	func removingByIdentityKeepsOrder() throws {
		let session = TestServerSession()
		let first = try transfer(on: session, filename: "one.jpg")
		let second = try transfer(on: session, filename: "two.jpg")
		let third = try transfer(on: session, filename: "three.jpg")

		let model = FileTransferList(registry: registry)
		registry.add(first)
		registry.add(second)
		registry.add(third)

		/* `add` puts the newest transfer first, which is the order the list
		 shows; removal has to leave the rest of that order alone. */
		#expect(model.transfers.map(\.uniqueIdentifier) == [third, second, first].map(\.uniqueIdentifier))

		model.remove([second])

		#expect(model.transfers.map(\.uniqueIdentifier) == [third, first].map(\.uniqueIdentifier))
		#expect(model.visibleTransfers.map(\.uniqueIdentifier) == [third, first].map(\.uniqueIdentifier))
	}

	/// A listed transfer keeps its connection alive, so one that stayed listed
	/// would keep a deleted connection in memory for as long as the app runs.
	@Test("Deleting a connection ends its transfers and no others")
	func deletingAConnectionRemovesItsTransfers() throws {
		let deleted = TestServerSession()
		let kept = TestServerSession()
		let sent = sender(on: deleted, filename: "sent.bin")
		sent.enter(.negotiating(.waitingForPeer))
		registry.add(sent)
		try registry.add(transfer(on: deleted, filename: "received.bin"))
		let other = try transfer(on: kept, filename: "other.bin")
		registry.add(other)
		center.model.selection = [sent.uniqueIdentifier, other.uniqueIdentifier]

		ChatSessionWillDestroySession(subject: deleted).post()

		#expect(registry.transfers.map(\.uniqueIdentifier) == [other.uniqueIdentifier])
		#expect(center.model.selection == [other.uniqueIdentifier])
		#expect(sent.phase.isRunning == false)
	}

	@Test("The model owns newest-first ordering, filtering, and selection")
	func modelOwnsListState() throws {
		let session = TestServerSession()
		let incoming = try transfer(on: session, filename: "incoming.jpg")
		let outgoing = sender(on: session, filename: "outgoing.jpg")

		let model = FileTransferList(registry: registry)
		registry.add(incoming)
		registry.add(outgoing)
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
		let model = FileTransferList(registry: registry)
		registry.add(offered)
		registry.add(failed)

		#expect(model.startActionTitle(for: [offered.uniqueIdentifier]) == String(localized: .FileTransfer.acceptTransfer))
		#expect(model.startActionTitle(for: [failed.uniqueIdentifier]) == String(localized: .FileTransfer.retryTransfer))
		/* Two rows that would do different things share the generic verb. */
		#expect(
			model.startActionTitle(for: [offered.uniqueIdentifier, failed.uniqueIdentifier])
				== String(localized: .FileTransfer.startTransfer)
		)
		/* An outgoing offer is started, never "accepted". */
		let outgoing = sender(on: session, filename: "outgoing.jpg")
		registry.add(outgoing)
		#expect(model.startActionTitle(for: [outgoing.uniqueIdentifier]) == String(localized: .FileTransfer.startTransfer))
	}

	// MARK: - Notifications and rows

	@Test("Accept uses the default destination and Download To asks for a one-off folder")
	func notificationUsesNormalDestination() throws {
		let destination = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
			.appendingPathComponent(UUID().uuidString, isDirectory: true)
		let center = FileTransferStore(registry: registry, defaultDownloadDestinationURL: destination)
		let offered = try transfer(on: TestServerSession(), filename: "file.bin")
		registry.add(offered)
		center.model.filter = .sending
		#expect(center.respondToNotification(
			for: offered.uniqueIdentifier,
			sessionIdentifier: offered.sessionId,
			accept: false
		))
		center.model.activate(restoring: .sending)
		#expect(center.model.filter == .all && center.model.selection == [offered.uniqueIdentifier])
		#expect(!center.model.isChoosingDestination)
		#expect(center.respondToNotification(
			for: offered.uniqueIdentifier,
			sessionIdentifier: offered.sessionId,
			accept: true
		))
		#expect(!center.model.isChoosingDestination && center.pendingDestinationTransferIDs.isEmpty)
		#expect(offered.path == destination.path)
		#expect(!center.respondToNotification(for: "stale", sessionIdentifier: nil, accept: true))
		#expect(!center.respondToNotification(for: offered.uniqueIdentifier, sessionIdentifier: "other", accept: true))

		let oneOff = try transfer(on: TestServerSession(), filename: "file.bin")
		registry.add(oneOff)
		center.perform(.downloadTo, on: [oneOff.uniqueIdentifier])
		#expect(center.model.isChoosingDestination)
		#expect(center.pendingDestinationTransferIDs == [oneOff.uniqueIdentifier])
		#expect(oneOff.path == nil)
	}

	@Test("An ACKless completion stays explicit in the transfer row")
	func acklessRowStatus() {
		let transfer = sender(on: TestServerSession(), filename: "file.bin")
		transfer.enter(.complete(.unacknowledged))
		let unacknowledged = String(localized: .FileTransfer.sentToWithoutAPeerAcknowledgement("alice"))
		#expect(FileTransferRowPresentation(transfer: transfer).status == unacknowledged)
		transfer.enter(.complete(.acknowledged))
		#expect(FileTransferRowPresentation(transfer: transfer).status != unacknowledged)
	}

	private func sender(on session: ServerSession, filename: String) -> DCCFileTransfer {
		DCCFileTransfer(
			session: session, registry: registry, role: .sendListening, peerNickname: "alice",
			filename: filename, totalFilesize: 1024
		)
	}

	private func transfer(
		on session: ServerSession,
		filename: String
	) throws -> DCCFileTransfer {
		try #require(DCCFileTransfer.receiver(
			for: session,
			registry: registry,
			nickname: "alice",
			endpoint: DCCPeerEndpoint(address: "203.0.113.5", port: 1234),
			filename: filename,
			filesize: 1024,
			token: nil
		))
	}
}
