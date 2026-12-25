// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

enum FileTransferLimits {
	static let receiverHardLimit = 120
	/// The largest offer that downloads without being accepted, even from a
	/// known peer. Anything larger waits for the user.
	nonisolated static let automaticDownloadSizeLimit: UInt64 = 512 * 1024 * 1024
	static let maintenanceInterval: TimeInterval = 1
	static let speedRecordCount = 10
	static let connectTimeout: Duration = .seconds(30)
	static let sendTimeout: Duration = .seconds(30)
	static let resumeAcceptTimeout: Duration = .seconds(10)
	/// How long an offer keeps its port open for a person to accept it.
	static let offerAcceptanceTimeout: Duration = .seconds(300)
	static let reverseOfferTimeout: Duration = .seconds(120)

	/// The upload limit the user chose, or `nil` for none.
	static var uploadBytesPerSecond: UInt64? {
		let kilobytes = UInt64(SettingsKeys.FileTransfers.uploadSpeedLimit.value)
		return kilobytes == 0 ? nil : kilobytes * 1024
	}
}

/// Owns one DCC file transfer: what the user sees of it, and the negotiation
/// that surrounds it.
///
/// The bytes themselves belong to a ``DCCTransfer`` actor. The transfer starts
/// one, follows its `AsyncStream` of events on the main actor, and turns them
/// into the phase the window, the session and the maintenance timer read.
@MainActor
@Observable
final class DCCFileTransfer {
	@ObservationIgnored var session: ServerSession?
	@ObservationIgnored let sessionId: String

	/** The registry this transfer is listed in.

	 It owns the maintenance timer every running transfer is ticked by and knows
	 the tokens already in use, neither of which a single transfer can answer for
	 itself. Weak because the registry owns the transfer: this is the way back up,
	 not a second owner. */
	@ObservationIgnored weak var registry: DCCFileTransferRegistry?

	/// Where the transfer is. Changes through ``enter(_:)``.
	private(set) var phase = FileTransferPhase.stopped
	private(set) var role: FileTransferRole
	private(set) var totalFilesize: UInt64
	/// How much of the file has crossed, and so where the next connection
	/// continues from.
	var processedFilesize: UInt64 = 0
	@ObservationIgnored var currentRecord: UInt64 = 0
	/// The folder the file is in, or goes to.
	var path: String?
	/// What the file is called. A download may end up with another name than the
	/// one it was offered under, when that one is taken.
	var filename: String
	/// The name both ends use for the file in the negotiation.
	@ObservationIgnored let wireFilename: String
	var peerNickname: String
	/// Where the peer can be reached, or where a reverse sender says it is.
	@ObservationIgnored var peerEndpoint: DCCPeerEndpoint?
	/// The port an offer of this side named, which the router may have chosen.
	@ObservationIgnored var advertisedPort: UInt16?
	/// The token of a reverse offer of this side, made anew for each one.
	@ObservationIgnored var offerToken: String?
	let uniqueIdentifier = UUID().uuidString

	var speedRecords: [UInt64] = []
	/// Offered or accepted as `DCC SSEND`. Fixed for the transfer's life, Try
	/// Again and resume included: a secure transfer never falls back to plain.
	let security: DCCOfferSecurity
	/// What TLS negotiated on the last connection of a secure transfer.
	var secureSession: DCCSecureSessionInfo?
	/// Whether the offer answered an XDCC request of this user's.
	private(set) var origin: FileTransferOrigin

	/// The descriptor this transfer reads from or writes into, and the
	/// authority for all byte I/O and resume validation.
	@ObservationIgnored var ownedFile: DCCTransferFile?

	/** The directory the user let us reach, kept after the descriptor is gone.

	 The row still has to open and reveal the file once the transfer is closed,
	 which is why this outlives ``ownedFile`` rather than being read off it. An
	 inactive capability URL, not an outstanding security-scope lease. */
	var fileAccessURL: URL?
	@ObservationIgnored var destinationAccessURL: URL?

	/// What the negotiation this transfer is in the middle of has in flight.
	/// Nothing outside the transfer itself reads any of it, and no view does,
	/// which is why a step starting or finishing does not redraw a row.
	@ObservationIgnored var negotiation = FileTransferNegotiation()

	@ObservationIgnored var stopTask: Task<Void, Never>?
	/// Keeps the Mac working on the transfer while it runs.
	@ObservationIgnored private var activity: NSObjectProtocol?
	@ObservationIgnored private var lifecycleNotifications = NotificationSubscriptions()
	@ObservationIgnored private var peerNicknameObservation: NotificationCenter.ObservationToken?

	/// Who offered the file this side downloads, as the server knew them then.
	@ObservationIgnored private var peerIdentity = DCCPeerIdentity.unknown

	var canStart: Bool {
		phase.canStart
	}

	init(
		session: ServerSession,
		registry: DCCFileTransferRegistry,
		role: FileTransferRole,
		peerNickname: String,
		filename: String,
		totalFilesize: UInt64,
		security: DCCOfferSecurity = .plain,
		origin: FileTransferOrigin = .offer
	) {
		self.session = session
		self.registry = registry
		sessionId = session.uniqueIdentifier
		self.role = role
		self.peerNickname = peerNickname
		self.filename = filename
		wireFilename = filename.safeFilename
		self.totalFilesize = totalFilesize
		self.security = security
		self.origin = origin
		lifecycleNotifications.observe(ServerSessionDidDisconnect.self, of: session) { [weak self] _ in
			self?.sessionDisconnected()
		}
		/* A NICK must update the destination before another main-actor operation
		 can send an offer, including the turn that resumes file preparation. */
		peerNicknameObservation = NotificationCenter.default
			.addObserver(of: session, for: ServerSessionNicknameChanged.self) { [weak self] change in
				self?.peerNicknameChanged(from: change.oldNickname, to: change.newNickname)
			}
	}

	private func stopObservingSession() {
		lifecycleNotifications.cancelAll()
		guard let peerNicknameObservation else { return }
		NotificationCenter.default.removeObserver(peerNicknameObservation)
		self.peerNicknameObservation = nil
	}

	isolated deinit {
		stopObservingSession()
		let transfer = negotiation.tearDown()
		endActivity()
		let file = ownedFile
		let stopping = stopTask
		Task {
			await stopping?.value
			await transfer?.cancel()
			await file?.close()
		}
	}

	static func receiver(
		for session: ServerSession,
		registry: DCCFileTransferRegistry,
		nickname: String,
		address: String,
		port: UInt16,
		filename: String,
		filesize: UInt64,
		token: String?,
		security: DCCOfferSecurity = .plain,
		origin: FileTransferOrigin = .offer,
		identity: DCCPeerIdentity = .unknown
	) -> DCCFileTransfer? {
		guard filename.safeFilename.isEmpty == false else { return nil }
		let transfer = DCCFileTransfer(
			session: session, registry: registry, role: receivingRole(token: token), peerNickname: nickname,
			filename: filename, totalFilesize: filesize, security: security, origin: origin
		)
		transfer.peerEndpoint = DCCPeerEndpoint(address: address, port: port)
		transfer.peerIdentity = identity
		return transfer
	}

	/// The part this side plays for an offer that carried `token`.
	private static func receivingRole(token: String?) -> FileTransferRole {
		guard let token, token.isEmpty == false else { return .receiveDialing }
		return .receiveListening(token: token)
	}

	static func sender(
		for session: ServerSession,
		registry: DCCFileTransferRegistry,
		nickname: String,
		path: String,
		accessURL: URL? = nil,
		security: DCCOfferSecurity = .plain,
		fileFactory: @Sendable (URL, Bool, URL?) async throws -> DCCTransferFile = { url, receiving, accessURL in
			try await DCCTransferFile.open(url: url, receiving: receiving, accessURL: accessURL)
		}
	) async -> DCCFileTransfer? {
		/* Made before the file is opened, so that it follows the peer's NICK
		 while that takes its time. */
		let url = URL(fileURLWithPath: path)
		let transfer = DCCFileTransfer(
			session: session, registry: registry,
			role: SettingsKeys.FileTransfers.requestsAreReversed.value ? .sendReverse : .sendListening,
			peerNickname: nickname, filename: url.lastPathComponent, totalFilesize: 0, security: security
		)
		transfer.path = url.deletingLastPathComponent().path

		let file: DCCTransferFile
		do {
			file = try await fileFactory(url, false, accessURL)
		} catch {
			DirectConnectionLog.transfer.error(
				"Could not open \(url.lastPathComponent, privacy: .private) to send: \(error.localizedDescription, privacy: .public)"
			)
			return nil
		}
		guard !Task.isCancelled else {
			await file.close()
			return nil
		}
		transfer.takeOwnership(of: file)
		transfer.totalFilesize = file.initialSize
		return transfer
	}

	/// Takes the descriptor, and the directory reservation that came with it.
	func takeOwnership(of file: DCCTransferFile) {
		ownedFile = file
		fileAccessURL = file.accessURL
	}

	/// Moves the transfer to `phase`, and has the registry tick it while its bytes
	/// are moving.
	func enter(_ phase: FileTransferPhase) {
		let wasActive = self.phase.isActive
		self.phase = phase
		if phase.isActive != wasActive {
			registry?.updateMaintenanceTimer()
		}
	}

	// MARK: - Taking a new offer of the same file

	/** Whether an offer is for the file this download has a part of, from the
	 same person and just as well protected, and the download is idle.

	 The nickname alone does not make it the same person: whoever took it since
	 could add bytes of their own to the part. Their offer is a new download. */
	func canAdopt(
		_ offered: DCCOfferKey, by identity: DCCPeerIdentity, filesize: UInt64, security: DCCOfferSecurity
	) -> Bool {
		role.isSender == false && ownedFile != nil && canStart && isWith(offered.peer)
			&& peerIdentity.isSamePerson(as: identity, caseMapping: offered.peer.caseMapping)
			&& wireFilename == offered.filename && totalFilesize == filesize && self.security == security
	}

	/// Goes on from an offer the peer made for the file this download already
	/// has a part of. The part stays, and starting asks to resume it.
	func adopt(_ endpoint: DCCPeerEndpoint, from identity: DCCPeerIdentity, token: String?, origin: FileTransferOrigin) {
		role = Self.receivingRole(token: token)
		peerEndpoint = endpoint
		/* An offer without an account does not make a known one unknown. */
		if identity.account != nil || peerIdentity.account == nil {
			peerIdentity = identity
		}
		self.origin = origin
		enter(.stopped)
	}
}

// MARK: - How the negotiation names the transfer

extension DCCFileTransfer {
	/// Whether the transfer is with `peer`, on the network the peer is on.
	func isWith(_ peer: DCCTransferPeer) -> Bool {
		sessionId == peer.sessionID && peer.isNamed(peerNickname)
	}

	/// The token of a reverse transfer, whichever side made the offer.
	var token: String? {
		switch role {
		case let .receiveListening(token): token
		case .sendReverse: offerToken
		case .sendListening, .receiveDialing: nil
		}
	}

	/// The port that names a transfer without a token in RESUME and ACCEPT.
	var negotiatedPort: UInt16? {
		switch role {
		case .sendListening: advertisedPort
		case .receiveDialing: peerEndpoint?.port
		case .sendReverse, .receiveListening: nil
		}
	}
}

// MARK: - Where the transfer's file is

extension DCCFileTransfer {
	var fileURL: URL? {
		path.map { URL(fileURLWithPath: $0).appendingPathComponent(filename) }
	}

	var localFile: FileTransferLocalFile? {
		fileURL.map { FileTransferLocalFile(url: $0, accessURL: fileAccessURL ?? $0) }
	}
}

// MARK: - Ordering the tasks a transfer leaves behind

extension DCCFileTransfer {
	/** Chains `step` onto the transfer's stop sequence.

	 Tearing a transfer down means cancelling an actor and closing a descriptor,
	 both of which take an await. Two teardowns that overlap close a file the
	 other is still writing, so each one waits for the one before it. */
	func enqueueStop(_ step: @escaping @Sendable () async -> Void) {
		let stopping = stopTask
		stopTask = Task {
			await stopping?.value
			await step()
		}
	}

	/** Whether a task started for `run` still speaks for this transfer.

	 A transfer that was stopped and started again is a new run, and the
	 timeouts and negotiation steps the old one left behind must not report into
	 the one that replaced it. Cancellation is the other half of the same
	 question, which is why both are asked here. */
	func isCurrent(_ run: UUID) -> Bool {
		Task.isCancelled == false && negotiation.runID == run
	}
}

// MARK: - Progress

extension DCCFileTransfer {
	var remainingByteCount: UInt64 {
		totalFilesize > processedFilesize ? totalFilesize - processedFilesize : 0
	}

	/// Folds the last second's bytes into the rolling average the row's speed
	/// and time-remaining are read from.
	func onMaintenanceTimer() {
		guard phase.isActive else {
			assertionFailure("Maintenance timer fired for an inactive transfer")
			return
		}

		speedRecords.append(currentRecord)
		if speedRecords.count > FileTransferLimits.speedRecordCount {
			speedRecords.removeFirst()
		}
		currentRecord = 0
	}
}

// MARK: - Runs

extension DCCFileTransfer {
	/// Ends whatever run there was and clears what it measured. The offset
	/// stays: it is where the new run continues from.
	func beginRun() {
		endRun()
		currentRecord = 0
		speedRecords.removeAll(keepingCapacity: true)
		secureSession = nil
	}

	private func endRun() {
		negotiation.cancelPendingWork()
		stopTransfer()
		endActivity()
	}

	func prepareForPermanentDestruction() {
		closeAndPostNotification(false)
		stopObservingSession()
		releaseOwnedFile()
	}

	func close() {
		closeAndPostNotification(true)
	}

	func closeAndPostNotification(_ postNotification: Bool) {
		endRun()
		/* A failure keeps its descriptor and its partial bytes: that is the whole
		 of what Try Again has left to resume from. */
		if phase.isComplete {
			releaseOwnedFile()
		}
		if phase.isFinished == false {
			enter(.stopped)
		}
		if postNotification {
			postCompletionNotificationIfNeeded()
		}
	}

	func close(with failure: FileTransferFailure, retry: FileTransferPhase.Retry = .resume) {
		enter(.failed(failure, retry: retry))
		close()
	}

	private func peerNicknameChanged(from oldNickname: String, to newNickname: String) {
		guard let session,
		      session.supportInfo.casefoldString(peerNickname) == session.supportInfo.casefoldString(oldNickname)
		else {
			return
		}
		peerNickname = newNickname
	}

	/// A transfer still negotiating cannot finish without the connection it was
	/// negotiated over; one already moving bytes is on its own socket.
	private func sessionDisconnected() {
		guard phase.isNegotiating else { return }
		close(with: .notConnectedToIRC)
	}

	func releaseOwnedFile() {
		guard let file = ownedFile else { return }
		ownedFile = nil
		enqueueStop { await file.close() }
	}

	/// What a running transfer asks of the system. An idle Mac only stays awake
	/// for one when the user chose that.
	static func activityOptions(preventingIdleSleep: Bool) -> ProcessInfo.ActivityOptions {
		preventingIdleSleep ? .userInitiated : .userInitiatedAllowingIdleSystemSleep
	}

	func beginActivity() {
		endActivity()
		activity = ProcessInfo.processInfo.beginActivity(
			options: Self.activityOptions(
				preventingIdleSleep: SettingsKeys.FileTransfers.preventIdleSystemSleep.value
			),
			reason: "Transferring file"
		)
	}

	private func endActivity() {
		guard let activity else { return }
		ProcessInfo.processInfo.endActivity(activity)
		self.activity = nil
	}

	private func postCompletionNotificationIfNeeded() {
		guard let session else { return }

		let type: UserNotificationEvent
		switch phase {
		case .failed:
			type = role.isSender ? .fileTransferSendFailed : .fileTransferReceiveFailed
		case .complete:
			type = role.isSender ? .fileTransferSendSuccessful : .fileTransferReceiveSuccessful
		case .stopped, .negotiating, .awaitingCertificate, .transferring:
			return
		}

		session.notifyFileTransfer(
			type,
			nickname: peerNickname,
			filename: filename,
			filesize: totalFilesize,
			requestIdentifier: uniqueIdentifier
		)
	}
}
