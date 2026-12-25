// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Observation

/// Which transfer directions the window is showing.
enum FileTransferDirectionFilter: String, CaseIterable, Identifiable, Sendable {
	case all
	case sending
	case receiving

	var id: String {
		rawValue
	}

	func transfers<Transfer>(
		in transfers: [Transfer],
		isSender: (Transfer) -> Bool
	) -> [Transfer] {
		switch self {
		case .all:
			transfers
		case .sending:
			transfers.filter(isSender)
		case .receiving:
			transfers.filter { isSender($0) == false }
		}
	}
}

enum FileTransferAction: Sendable {
	case start
	case downloadTo
	case stop
	case remove
	case open
	case reveal
	case preview
	/// Show the certificate the peer of a secure transfer presented.
	case showCertificate

	/** The toolbar's commands for the selection, in order, and whether each
	 holds its place when the window is too narrow for all of them.

	 Starting and stopping the selected transfer are what the window is for, so
	 they stay in view; the others go into the toolbar's overflow menu first. */
	static let toolbarCommands: [FileTransferAction] = [.start, .stop, .downloadTo, .preview, .showCertificate]

	var keepsToolbarPlace: Bool {
		switch self {
		case .start, .stop: true
		case .downloadTo, .remove, .open, .reveal, .preview, .showCertificate: false
		}
	}
}

/// An XDCC request the File Transfers window lists until its bot answers.
struct PendingXDCCRequest: Identifiable {
	let request: XDCCRequest
	weak var session: ServerSession?
	let sessionIdentifier: String

	init(request: XDCCRequest, session: ServerSession) {
		self.request = request
		self.session = session
		sessionIdentifier = session.uniqueIdentifier
	}

	var id: XDCCRequest.ID {
		request.id
	}
}

extension UInt64 {
	/// The sum, or the largest value when that does not fit.
	func addingSaturating(_ other: UInt64) -> UInt64 {
		let (sum, overflow) = addingReportingOverflow(other)
		return overflow ? .max : sum
	}
}

@Observable
final class FileTransferList {
	private(set) var transfers: [FileTransfer] = []
	/// The XDCC requests still waiting for their bot, oldest first.
	private(set) var xdccRequests: [PendingXDCCRequest] = []
	var selection: Set<String> = []
	private var hasActivated = false
	private var hasExplicitReveal = false

	func reveal(_ identifier: String) {
		hasExplicitReveal = true
		filter = .all
		selection = [identifier]
	}

	/// Scene restoration is a launch default; a notification's explicit target
	/// and subsequent user edits take precedence for this model's lifetime.
	func activate(restoring savedFilter: FileTransferDirectionFilter) {
		guard !hasActivated else { return }
		hasActivated = true
		if !hasExplicitReveal {
			filter = savedFilter
		}
	}

	/// The access Quick Look and the share sheet are holding, which outlives the
	/// row menu that opened either one.
	let fileAccess = FileTransferFileAccess()

	var isChoosingDestination = false
	var filter = FileTransferDirectionFilter.all {
		didSet { retainVisibleSelection() }
	}

	var visibleTransfers: [FileTransfer] {
		filter.transfers(in: transfers, isSender: \.role.isSender)
	}

	var stoppedTransfers: [FileTransfer] {
		transfers.filter { $0.phase.isRunning == false }
	}

	var activeTransfers: [FileTransfer] {
		transfers.filter(\.phase.isActive)
	}

	/** How many downloads are actually in flight or still waiting to start.

	 Fresh offers are stopped until the user accepts them. They must count too,
	 or a peer can add unlimited unanswered offers. Completed and failed rows
	 stay in the list without spending the limit. */
	var receiverCount: Int {
		transfers.count(where: Self.hasDownloadAhead)
	}

	private static func hasDownloadAhead(_ transfer: FileTransfer) -> Bool {
		transfer.role.isSender == false && (transfer.phase.isRunning || transfer.phase == .stopped)
	}

	/// How many bytes the downloads that are running, negotiating or still
	/// unanswered have left to write, which is what a new offer has to find
	/// room beside. `excluding` is the transfer whose own size the caller adds
	/// separately: the candidate is already in the list when either check
	/// runs, and counting it here would charge it to itself twice.
	func pendingReceiveByteCount(excluding: FileTransfer? = nil) -> UInt64 {
		transfers.reduce(into: UInt64(0)) { total, transfer in
			guard transfer !== excluding, Self.hasDownloadAhead(transfer) else { return }
			// The sizes are whatever the peers claimed, so their sum may not fit.
			total = total.addingSaturating(transfer.remainingByteCount)
		}
	}

	var canClearStoppedTransfers: Bool {
		stoppedTransfers.isEmpty == false
	}

	/// Replaces one session's waiting requests with what it holds now.
	func replaceXDCCRequests(_ requests: [PendingXDCCRequest], of sessionIdentifier: String) {
		xdccRequests = xdccRequests.filter { $0.sessionIdentifier != sessionIdentifier } + requests
		xdccRequests.sort { $0.request.requestedAt < $1.request.requestedAt }
	}

	func add(_ transfer: FileTransfer) {
		transfers.insert(transfer, at: 0)
	}

	/// Lists a transfer first, as a new one is.
	func moveToTop(_ transfer: FileTransfer) {
		transfers.removeAll { $0 === transfer }
		add(transfer)
	}

	func remove(_ removedTransfers: [FileTransfer]) {
		let identifiers = Set(removedTransfers.map(\.uniqueIdentifier))
		transfers.removeAll { identifiers.contains($0.uniqueIdentifier) }
		selection.subtract(identifiers)
		selectionDidChange()
	}

	func transfers(with identifiers: Set<String>) -> [FileTransfer] {
		transfers.filter { identifiers.contains($0.uniqueIdentifier) }
	}

	func contextSelection(for identifier: String) -> Set<String> {
		selection.contains(identifier) ? selection : [identifier]
	}

	func canPerform(_ action: FileTransferAction, on identifiers: Set<String>? = nil) -> Bool {
		let selected = transfers(with: identifiers ?? selection)
		guard selected.isEmpty == false else { return false }

		switch action {
		case .start:
			return selected.contains(where: \.canStart)
		case .downloadTo:
			return selected.contains { $0.role.isSender == false && $0.canStart && $0.path == nil }
		case .stop:
			return selected.contains { $0.phase.isRunning }
		case .remove:
			return true
		case .open, .reveal:
			return selected.contains { localFile(of: $0) != nil }
		case .preview:
			return selected.allSatisfy { localFile(of: $0) != nil }
		case .showCertificate:
			return selected.count == 1 && selected.first?.secureSession?.peer != nil
		}
	}

	/** What the button that starts `identifiers` should be called.

	 An offer that has arrived and not been answered is accepted, not started,
	 and a transfer that failed for a reason a retry can get past is tried
	 again. A mixed selection has no one answer, so it keeps the generic verb. */
	func startActionTitle(for identifiers: Set<String>? = nil) -> String {
		let startable = transfers(with: identifiers ?? selection).filter(\.canStart)
		if startable.isEmpty == false, startable.allSatisfy(\.phase.isFailed) {
			return String(localized: .FileTransfer.retryTransfer)
		}
		if startable.isEmpty == false, startable.allSatisfy({ $0.role.isSender == false && $0.phase == .stopped }) {
			return String(localized: .FileTransfer.acceptTransfer)
		}
		return String(localized: .FileTransfer.startTransfer)
	}

	func selectedFileURLs(for identifiers: Set<String>? = nil) -> [URL] {
		selectedLocalFiles(for: identifiers).map(\.url)
	}

	func selectedLocalFiles(for identifiers: Set<String>? = nil) -> [FileTransferLocalFile] {
		transfers(with: identifiers ?? selection).compactMap { localFile(of: $0) }
	}

	/// The files a share of `identifiers` puts in front of the user.
	func shareableFileURLs(for identifiers: Set<String>) -> [URL] {
		fileAccess.share(selectedLocalFiles(for: identifiers))
	}

	var previewItems: [URL] {
		selectedFileURLs()
	}

	func presentPreview() {
		fileAccess.presentPreview(of: selectedLocalFiles())
	}

	func selectionDidChange() {
		fileAccess.previewSelectionChanged(to: selectedLocalFiles())
	}

	private func retainVisibleSelection() {
		selection.formIntersection(Set(visibleTransfers.map(\.uniqueIdentifier)))
	}

	/// The transfer's local file, if there is one a menu item can act on.
	///
	/// A download that has not completed has nothing to open, and a file the
	/// user moved or deleted since is no longer there to reveal.
	private func localFile(of transfer: FileTransfer) -> FileTransferLocalFile? {
		if transfer.role.isSender == false, transfer.phase.isComplete == false {
			return nil
		}

		guard let file = transfer.localFile,
		      file.withAccess({ FileManager.default.fileExists(atPath: $0.path) })
		else {
			return nil
		}

		return file
	}
}
