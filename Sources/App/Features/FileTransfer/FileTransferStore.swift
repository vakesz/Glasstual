// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import os

@MainActor
final class FileTransferStore {
	let model = FileTransferList()

	/// Ticks while bytes are moving, so every row's speed and time remaining are
	/// read on one cadence.
	private lazy var maintenanceTimer = SessionTimer { [weak self] _ in
		self?.onMaintenanceTimer()
	}

	var senderPreparations: [UUID: Task<Void, Never>] = [:]
	var customDownloadDestinationURL: URL?
	let defaultDownloadDestinationURL: URL?
	/// Whether the volume a path is on can take so many bytes. The volume
	/// itself answers, except in tests.
	private let hasRoom: @MainActor (String?, UInt64) -> Bool
	/// Where the transfer list is shown. A store without scenes shows none.
	private let scenes: ApplicationScenes?
	var pendingDestinationTransferIDs: Set<String> = []
	let workspace = FileTransferWorkspace()
	private lazy var notifications = NotificationSubscriptions()

	init(
		scenes: ApplicationScenes? = nil,
		defaultDownloadDestinationURL: URL? = ApplicationPaths.userDownloadsURL,
		hasRoom: @escaping @MainActor (String?, UInt64) -> Bool = FileTransferStore.destination(_:hasRoomFor:)
	) {
		self.scenes = scenes
		self.defaultDownloadDestinationURL = defaultDownloadDestinationURL
		self.hasRoom = hasRoom
		notifications.observe(ChatSessionWillDestroySession.self) { [weak self] message in
			self?.sessionWillBeDestroyed(message)
		}
	}

	func present() {
		scenes?.open(ApplicationSceneID.fileTransfers)
	}

	func dismiss() {
		scenes?.dismiss(ApplicationSceneID.fileTransfers)
	}

	isolated deinit {
		notifications.cancelAll()
		senderPreparations.values.forEach { $0.cancel() }

		customDownloadDestinationURL?.stopAccessingSecurityScopedResource()
	}
}

extension FileTransferStore {
	/** Whether the volume `path` is on can still take `byteCount` bytes.

	 `volumeAvailableCapacityForImportantUsage` is the figure that accounts for
	 what the system would purge to make room, which is what a download the user
	 asked for gets to use. A volume that will not answer at all — a network
	 mount, a path that does not exist yet — is not evidence of being full, so
	 the transfer is allowed to try and to fail the ordinary way. */
	static func destination(_ path: String?, hasRoomFor byteCount: UInt64) -> Bool {
		guard byteCount > 0, let path, path.isEmpty == false else {
			return true
		}

		let values = try? URL(fileURLWithPath: path).resourceValues(
			forKeys: [.volumeAvailableCapacityForImportantUsageKey]
		)

		guard let available = values?.volumeAvailableCapacityForImportantUsage else {
			return true
		}

		return available >= 0 && UInt64(available) >= byteCount
	}

	func prepareForApplicationTermination() {
		senderPreparations.values.forEach { $0.cancel() }
		senderPreparations.removeAll()
		workspace.cancelPendingWork()
		for transfer in model.transfers {
			transfer.prepareForPermanentDestruction()
		}

		customDownloadDestinationURL?.stopAccessingSecurityScopedResource()
		customDownloadDestinationURL = nil
		dismiss()
	}

	/** Whether an offer downloads without the user accepting it.

	 Only when the user asked for that, only from a peer they already know — the
	 whole network can send an offer — and only up to a size that cannot fill a
	 disk on someone else's say-so. A file the user requested has no such limit.
	 Anything else waits in the list for Accept. */
	static func downloadsAutomatically(
		_ behavior: FileTransferRequestBehavior,
		peerIsKnown: Bool,
		isRequested: Bool,
		filesize: UInt64
	) -> Bool {
		behavior == .automaticallyDownload && peerIsKnown
			&& (isRequested || filesize <= FileTransferLimits.automaticDownloadSizeLimit)
	}

	func addReceiver(
		for session: ServerSession,
		nickname: String,
		address hostAddress: String,
		port hostPort: UInt16,
		filename: String,
		filesize totalFilesize: UInt64,
		token transferToken: String?,
		security: DCCOfferSecurity = .plain,
		origin: FileTransferOrigin = .offer,
		peerIsKnown: Bool
	) -> String? {
		guard model.receiverCount < FileTransferLimits.receiverHardLimit else {
			DirectConnectionLog.transfer.error(
				"Maximum receiver count of \(FileTransferLimits.receiverHardLimit, privacy: .public) exceeded"
			)
			/* Dropping the offer silently reads as the sender never sending it.
			 The user is the only one who can do anything about it — clear the
			 finished rows — so the user is the one who has to be told. */
			session.printDebugInformation(
				toConsole: ConnectionSafetyStrings.FileTransfer.refusedBecauseCrowded(sender: nickname)
			)
			return nil
		}

		/* Neither brings the window forward: the offer arrived unasked, and there
		 can be many. The row, the notification and the transcript line are how
		 the user hears of it. */
		let transfer: FileTransfer
		if let partial = model.transfers.first(where: {
			$0.canAdopt(
				offerFrom: nickname, on: session, wireFilename: filename.safeFilename, filesize: totalFilesize,
				security: security
			)
		}) {
			partial.adopt(address: hostAddress, port: hostPort, token: transferToken, origin: origin)
			model.moveToTop(partial)
			transfer = partial
		} else if let new = FileTransfer.receiver(
			for: session,
			center: self,
			nickname: nickname,
			address: hostAddress,
			port: hostPort,
			filename: filename,
			filesize: totalFilesize,
			token: transferToken,
			security: security,
			origin: origin
		) {
			model.add(new)
			transfer = new
		} else {
			return nil
		}

		if Self.downloadsAutomatically(
			SettingsKeys.FileTransfers.requestReplyAction.value,
			peerIsKnown: peerIsKnown,
			isRequested: origin != .offer,
			filesize: totalFilesize
		) {
			startAutomatically(transfer, on: session)
		}

		return transfer.uniqueIdentifier
	}

	/** Starts a download nobody has to accept.

	 The offer states its size, so whether there is room for it is settled before
	 anything is written. Without room it waits in the list like any other offer,
	 for the user to make some and accept it. */
	private func startAutomatically(_ transfer: FileTransfer, on session: ServerSession) {
		let destination = transfer.path ?? downloadDestinationURL?.path
		guard hasRoom(for: transfer, at: destination) else {
			DirectConnectionLog.transfer.error("Left an automatic download the destination volume has no room for")
			session.printDebugInformation(toConsole: ConnectionSafetyStrings.FileTransfer.notStartedWithoutSpace(
				filename: transfer.filename, sender: transfer.peerNickname
			))
			return
		}
		if transfer.path == nil {
			transfer.destinationAccessURL = customDownloadDestinationURL
		}
		transfer.open(withPath: destination)
	}

	/// Owns file preparation started by a synchronous menu or IRC command.
	func offerSender(
		for session: ServerSession, nickname: String, path: String, autoOpen: Bool,
		accessURL: URL? = nil, secure: Bool = false, completion: @escaping (String?) -> Void = { _ in }
	) {
		let identifier = UUID()
		senderPreparations[identifier] = Task { [weak self] in
			guard let self else { return }
			let result = await addSender(for: session, nickname: nickname, path: path,
			                             autoOpen: autoOpen, accessURL: accessURL, secure: secure)
			senderPreparations[identifier] = nil
			guard !Task.isCancelled else { return }
			completion(result)
		}
	}

	func addSender(
		for session: ServerSession,
		nickname: String,
		path: String,
		autoOpen: Bool,
		accessURL: URL? = nil,
		secure: Bool = false
	) async -> String? {
		let startupIdentifier = session.startup.identifier
		guard let controller = await FileTransfer.sender(
			for: session,
			center: self,
			nickname: nickname,
			path: path,
			accessURL: accessURL,
			security: secure ? .secure : .plain
		) else {
			return nil
		}

		guard !Task.isCancelled, !session.isTerminating, session.startup.identifier == startupIdentifier else {
			controller.prepareForPermanentDestruction()
			await controller.stopTask?.value
			return nil
		}
		present()
		model.add(controller)

		if autoOpen {
			controller.open()
		}

		return controller.uniqueIdentifier
	}

	func xdccRequestsDidChange(on session: ServerSession) {
		model.replaceXDCCRequests(
			session.xdcc.requests.map { PendingXDCCRequest(request: $0, session: session) },
			of: session.uniqueIdentifier
		)
	}

	/// Withdraws a request the Waiting for Bots section lists.
	func cancelXDCCRequest(_ pending: PendingXDCCRequest) {
		pending.session?.xdcc.cancel(pending.id)
	}

	func stopRequestedTransfers(from bot: String, on session: ServerSession) {
		let peer = session.supportInfo.casefoldString(bot)
		for transfer in model.transfers where transfer.sessionId == session.uniqueIdentifier
			&& transfer.role.isSender == false
			&& transfer.origin != .offer
			&& session.supportInfo.casefoldString(transfer.peerNickname) == peer
			&& transfer.phase.isRunning
		{
			transfer.closeAndPostNotification(false)
		}
	}

	func sessionWillBeDestroyed(_ message: ChatSessionWillDestroySession) {
		let session = message.subject
		model.replaceXDCCRequests([], of: session.uniqueIdentifier)
		removeFileTransfers(model.transfers.filter { $0.session === session })
	}

	func clearStoppedTransfers() {
		removeFileTransfers(model.stoppedTransfers)
	}

	func perform(_ action: FileTransferAction, on identifiers: Set<String>) {
		let transfers = model.transfers(with: identifiers)
		switch action {
		case .start:
			startTransfers(transfers)
		case .downloadTo:
			chooseDestination(for: transfers)
		case .stop:
			transfers.forEach { $0.closeAndPostNotification(false) }
		case .remove:
			removeFileTransfers(transfers)
		case .open:
			workspace.open(model.selectedLocalFiles(for: identifiers))
		case .reveal:
			workspace.reveal(model.selectedLocalFiles(for: identifiers))
		case .preview:
			model.selection = identifiers
			model.presentPreview()
		case .showCertificate:
			transfers.first.map(showCertificate(of:))
		}
	}

	/** Brings the transfer a notification names into view, and starts it when
	 the notification's Accept action asked for that.

	 Opening the notification is a request to see the transfer, so the filter is
	 widened to make sure the row it names is actually on screen. */
	func respondToNotification(for identifier: String, sessionIdentifier: String?, accept: Bool) -> Bool {
		guard let transfer = notifiedTransfer(identifier, of: sessionIdentifier) else { return false }
		model.reveal(identifier)
		if accept, !transfer.role.isSender, transfer.phase == .stopped {
			perform(.start, on: [identifier])
		}
		return true
	}

	/** Refuses the transfer a notification's Decline action names.

	 Answered where it was asked: the person has said what they wanted, and a
	 window they did not open has no business changing its filter and selection
	 on the strength of it.

	 An offer nobody accepted is removed outright. Stopping it did nothing — it
	 was already stopped — so Decline left the offer sitting in the list exactly
	 as it was. A transfer already under way is stopped instead, and stays listed
	 with whatever it got through. */
	@discardableResult
	func declineNotification(for identifier: String, sessionIdentifier: String?) -> Bool {
		guard let transfer = notifiedTransfer(identifier, of: sessionIdentifier) else { return false }
		if transfer.role.isSender == false, transfer.phase == .stopped {
			removeFileTransfers([transfer])
		} else {
			transfer.closeAndPostNotification(false)
		}
		return true
	}

	/// The transfer a notification names, if it is still listed and still
	/// belongs to the connection the notification was posted for.
	private func notifiedTransfer(_ identifier: String, of sessionIdentifier: String?) -> FileTransfer? {
		guard let transfer = fileTransfer(withUniqueIdentifier: identifier),
		      sessionIdentifier == nil || sessionIdentifier == transfer.sessionId
		else {
			return nil
		}

		return transfer
	}

	func updateMaintenanceTimer() {
		guard model.activeTransfers.isEmpty == false else {
			maintenanceTimer.stop()

			return
		}

		maintenanceTimer.startIfIdle(FileTransferLimits.maintenanceInterval, repeats: true)
	}

	func onMaintenanceTimer() {
		model.activeTransfers.forEach { $0.onMaintenanceTimer() }
	}

	/// Shows the certificate a secure transfer's peer presented, in the
	/// system's certificate sheet.
	private func showCertificate(of transfer: FileTransfer) {
		guard let peer = transfer.secureSession?.peer, let trust = peer.displayTrust() else { return }
		transfer.session?.environment.services.certificates?.presentChain(
			trust,
			title: transfer.peerNickname,
			closeButton: PromptStrings.Action.close
		)
	}

	private func startTransfers(_ transfers: [FileTransfer]) {
		let destination = downloadDestinationURL
		var pending: [FileTransfer] = []

		for transfer in transfers where transfer.canStart {
			if transfer.role.isSender {
				transfer.open()
			} else if let path = transfer.path {
				guard claimRoom(for: transfer, at: path) else { continue }
				transfer.open()
			} else if let destination {
				guard claimRoom(for: transfer, at: destination.path) else { continue }
				transfer.destinationAccessURL = customDownloadDestinationURL
				transfer.open(withPath: destination.path)
			} else {
				pending.append(transfer)
			}
		}

		chooseDestination(for: pending)
	}

	private func chooseDestination(for transfers: [FileTransfer]) {
		let pending = transfers.filter { $0.role.isSender == false && $0.canStart && $0.path == nil }
		guard pending.isEmpty == false else { return }
		pendingDestinationTransferIDs.formUnion(pending.map(\.uniqueIdentifier))
		model.isChoosingDestination = true
	}

	/** Answers the folder picker the pending downloads were waiting on.

	 A picker the user cancelled leaves the transfers where they were, ready to
	 be started again. One that failed has no folder to offer them, and saying
	 nothing left the rows looking as though Start had never been pressed. */
	func completeDestinationSelection(_ result: Result<URL, Error>) {
		let pending = model.transfers(with: pendingDestinationTransferIDs)
		pendingDestinationTransferIDs = []

		let url: URL
		switch result {
		case let .success(chosen):
			url = chosen
		case let .failure(error):
			guard (error as? CocoaError)?.code != .userCancelled else { return }
			DirectConnectionLog.transfer.error(
				"Could not choose a download folder: \(error.localizedDescription, privacy: .public)"
			)
			for transfer in pending where transfer.canStart {
				transfer.close(with: .transport(.fileUnwritable))
			}
			return
		}

		for transfer in pending {
			guard !transfer.role.isSender, transfer.canStart, claimRoom(for: transfer, at: url.path) else { continue }
			transfer.destinationAccessURL = url
			transfer.open(withPath: url.path)
		}
	}

	/** Whether the rest of the download fits at `path`.

	 The other downloads still owe their own bytes — the running ones to the
	 volume they are writing, the unanswered offers to the answers the user has
	 yet to give — so the room has to be there beside theirs. */
	private func hasRoom(for transfer: FileTransfer, at path: String?) -> Bool {
		hasRoom(path, transfer.remainingByteCount.addingSaturating(model.pendingReceiveByteCount(excluding: transfer)))
	}

	/// Whether the download the user started can start at `path`, failing it when
	/// it has no room there.
	private func claimRoom(for transfer: FileTransfer, at path: String) -> Bool {
		guard hasRoom(for: transfer, at: path) else {
			DirectConnectionLog.transfer.error("Refused to start a download the destination volume has no room for")
			transfer.close(with: .transport(.storageFull))
			return false
		}
		return true
	}

	private func removeFileTransfers(_ transfers: [FileTransfer]) {
		guard transfers.isEmpty == false else { return }

		for transfer in transfers {
			transfer.prepareForPermanentDestruction()
		}

		model.remove(transfers)
	}
}
