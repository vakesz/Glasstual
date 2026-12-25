// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network

/// What a ``DCCTransfer`` reports to whoever is driving it.
///
/// The sequence is always zero or one `listening`, then `connected`, then any
/// number of `progress`, then exactly one of `finished`/`failed`. A cancelled
/// transfer ends the stream without a terminal event.
nonisolated enum DCCTransferEvent: Sendable {
	case listening(port: UInt16)
	/// The connection is ready to carry the file. A secure transfer reports
	/// what TLS negotiated; its peer has already been decided on.
	case connected(DCCSecureSessionInfo?)
	case progress(processedBytes: UInt64)
	/// Everything was delivered.
	case finished(DCCTransfer.Completion)
	case failed(DCCTransferError)
}

/// One DCC file transfer: the socket, the file and the DCC acknowledgement
/// protocol, all owned by a single actor.
///
/// Nothing about a transfer is shared: the actor creates its own typed
/// Network.framework connection or listener, opens its own `FileHandle`, and
/// reports what it is doing through ``events``. The transport's async methods
/// run inside the transfer task, so the actor is the one place the transfer's
/// state lives.
actor DCCTransfer {
	nonisolated enum Completion: Equatable, Sendable {
		/// Everything arrived, and the file is complete at `path`.
		case received(path: String)
		case acknowledged
		/// All bytes were submitted and the ACKless peer closed cleanly. This
		/// does not claim that the peer persisted or acknowledged the file.
		case unacknowledged
	}

	/// Which end of the transfer this actor is.
	nonisolated enum Role: Sendable {
		case sender
		case receiver
	}

	struct Config: Sendable {
		var role: Role
		var endpoint: DCCEndpoint
		/// Plain DCC, or TLS with this side as the server when it listens and
		/// the client when it dials.
		var security: DCCSecurity
		/// The file to read from, or the file to write into. The caller
		/// reserves it: the actor only ever uses the descriptor it is handed,
		/// so nothing here can open a second file under the same name.
		var file: DCCTransferFile
		/// How many bytes the transfer announced. The receiver refuses to
		/// store more than this and the sender stops after it.
		var fileSize: UInt64
		/// Where in the file to resume, for a DCC `RESUME`.
		var resumeOffset: UInt64
		/// Only a connection from this address is accepted. Empty accepts the
		/// first connection, which is all a plain `DCC SEND` offers: we listen,
		/// the peer announces itself by arriving, and the protocol carries no
		/// token that could tell a stranger from the peer. The listener is
		/// closed once one connection is accepted.
		var expectedPeerAddress: String
		/// How long a single write may take before the transfer fails.
		var sendTimeout: Duration?
		var inactivityTimeout: Duration?
		/// The whole window a listening transfer has to bind a port and take
		/// the peer's connection, not a budget for each step in turn.
		var acceptanceTimeout: Duration?
		/// How long a sender that has sent everything waits after the last sign
		/// of progress from the receiver, and a receiver that has everything
		/// waits for the sender to close.
		var closeTimeout: Duration
		/// How fast to send, or `nil` for as fast as the connection takes it.
		var bytesPerSecond: UInt64?

		/** The default window for a listening transfer whose peer connects by
		 itself, as the sender of a reverse transfer does.

		 While the port is open the first connector wins, so the window is also
		 the exposure. */
		static let defaultAcceptanceTimeout: Duration = .seconds(90)

		init(
			role: Role,
			endpoint: DCCEndpoint,
			security: DCCSecurity = .plain,
			file: DCCTransferFile,
			fileSize: UInt64,
			resumeOffset: UInt64 = 0,
			expectedPeerAddress: String = "",
			sendTimeout: Duration? = .seconds(30),
			inactivityTimeout: Duration? = .seconds(30),
			acceptanceTimeout: Duration? = Config.defaultAcceptanceTimeout,
			closeTimeout: Duration = .seconds(30),
			bytesPerSecond: UInt64? = nil
		) {
			self.role = role
			self.endpoint = endpoint
			self.security = security
			self.file = file
			self.fileSize = fileSize
			self.resumeOffset = resumeOffset
			self.expectedPeerAddress = expectedPeerAddress
			self.sendTimeout = sendTimeout
			self.inactivityTimeout = inactivityTimeout
			self.acceptanceTimeout = acceptanceTimeout
			self.closeTimeout = closeTimeout
			self.bytesPerSecond = bytesPerSecond
		}
	}

	/// Progress is presentation data; byte I/O and DCC acknowledgements still
	/// happen for every block. Ten updates per second keep large transfers from
	/// asking the main actor to redraw a row for every 64 KiB block.
	static let progressInterval: Duration = .milliseconds(100)

	/// The transfer's progress, in order. Finishes when the transfer does.
	nonisolated let events: AsyncStream<DCCTransferEvent>

	private var config: Config
	private let eventContinuation: AsyncStream<DCCTransferEvent>.Continuation

	private var runTask: Task<Void, Never>?
	private var connection: DCCConnection?
	private var file: DCCTransferFile?
	private var bytesStarted = false
	private var submittedBytes: UInt64 = 0
	/// When the receiver last said it had more of the file.
	private var lastAcknowledgementAt: ContinuousClock.Instant?
	private var isCancelled = false
	private var hasFinished = false
	private var progressSampler = DCCProgressSampler(minimumInterval: DCCTransfer.progressInterval)

	init(config: Config) {
		let (stream, continuation) = AsyncStream<DCCTransferEvent>.makeStream()
		events = stream
		eventContinuation = continuation
		self.config = config
	}

	deinit {
		eventContinuation.finish()
	}

	/// Begins the transfer. Calling it twice does nothing the second time.
	func start() {
		guard runTask == nil, isCancelled == false else {
			return
		}

		runTask = Task { [self] in
			await run()
		}
	}

	/// Stops the transfer and ends ``events`` without a terminal event.
	func cancel() async {
		let running = runTask
		if isCancelled == false {
			isCancelled = true
			running?.cancel()
			tearDown()
			flushProgress()
			hasFinished = true
			eventContinuation.finish()
		}

		// Every caller must observe quiescence before releasing the file lease,
		// including a second cancellation while the first is still draining.
		await running?.value
		runTask = nil
	}

	/// RESUME changes the pending byte offset, never the listening socket.
	func commitResumeOffset(_ offset: UInt64) -> Bool {
		guard !Task.isCancelled, !isCancelled, !hasFinished, !bytesStarted,
		      offset > 0, offset <= config.fileSize else { return false }
		config.resumeOffset = offset
		return true
	}

	// MARK: - Running

	private func run() async {
		do {
			guard config.resumeOffset <= config.fileSize else { throw DCCTransferError.badParameter }
			file = config.file
			let connection = try await establishConnection()
			try Task.checkCancellation()
			bytesStarted = true
			submittedBytes = config.resumeOffset
			emit(.connected(connection.secureSession))

			let completion = switch config.role {
			case .sender: try await sendFile(over: connection)
			case .receiver: try await receiveFile(over: connection)
			}

			tearDown()
			finish(with: .finished(completion))
		} catch {
			tearDown()

			guard isCancelled == false, error is CancellationError == false else {
				hasFinished = true
				eventContinuation.finish()
				return
			}

			finish(with: .failed(DCCTransferError(mapping: error)))
		}
	}

	private func emit(_ event: DCCTransferEvent) {
		guard hasFinished == false else {
			return
		}
		if case let .progress(processedBytes) = event {
			if let bytes = progressSampler.record(processedBytes, at: .now) {
				eventContinuation.yield(.progress(processedBytes: bytes))
			}
			return
		}
		eventContinuation.yield(event)
	}

	private func flushProgress() {
		if let bytes = progressSampler.flush() {
			eventContinuation.yield(.progress(processedBytes: bytes))
		}
	}

	private func finish(with event: DCCTransferEvent) {
		guard hasFinished == false else {
			return
		}

		flushProgress()
		hasFinished = true
		eventContinuation.yield(event)
		eventContinuation.finish()
	}

	private func tearDown() {
		connection = nil

		file = nil
	}

	// MARK: - Establishing the connection

	private func establishConnection() async throws -> DCCConnection {
		let connection: DCCConnection

		switch config.endpoint {
		case let .connect(host, port, interfaceName, timeout):
			connection = try await DCCConnectionEndpoint.connect(
				toHost: host,
				port: port,
				interfaceName: interfaceName,
				timeout: timeout,
				handshake: handshake(as: .client)
			)
		case let .listen(portRange):
			let deadline = config.acceptanceTimeout.map { ContinuousClock.now + $0 }
			let session = try await DCCConnectionEndpoint.bind(
				portRange: portRange,
				deadline: deadline,
				handshake: handshake(as: .server)
			)

			emit(.listening(port: session.port))

			connection = try await DCCConnectionEndpoint.accept(
				on: session,
				expectedPeerAddress: config.expectedPeerAddress,
				sendTimeout: config.sendTimeout,
				deadline: deadline,
				log: DirectConnectionLog.transfer
			)
		}

		self.connection = connection

		return connection
	}

	private func handshake(as role: DCCTLSHandshake.Role) -> DCCTLSHandshake? {
		guard case let .tls(configuration) = config.security else { return nil }
		return DCCTLSHandshake(configuration: configuration, role: role)
	}

	// MARK: - Sending

	private nonisolated enum SendResult: Sendable {
		case sent
		case peer(Completion)
	}

	private func sendFile(over connection: DCCConnection) async throws -> Completion {
		guard let file else { throw DCCTransferError.fileUnreadable }
		return try await withThrowingTaskGroup(of: SendResult.self) { group in
			defer { group.cancelAll() }
			group.addTask { try await .peer(self.readAcknowledgements(over: connection)) }
			group.addTask {
				try await self.sendBlocks(from: file, over: connection)
				return .sent
			}
			var sent = false
			var completion: Completion?
			while let result = try await group.next() {
				switch result {
				case .sent:
					sent = true
					let sentAt = ContinuousClock.now
					group.addTask { throw try await self.stall(after: sentAt) }
				case let .peer(result):
					completion = result
				}
				if sent, let completion {
					return completion
				}
			}

			/* Both sides of the group finished without agreeing on a verdict,
			 which only happens if the connection went away underneath them. */
			throw DCCTransferError.closedByPeer
		}
	}

	/** Waits for the receiver to go quiet once everything has been sent.

	 The last bytes may still be crossing a slow connection, so the wait starts
	 again each time the receiver acknowledges more of the file. */
	private func stall(after sentAt: ContinuousClock.Instant) async throws -> DCCTransferError {
		var quietSince = sentAt
		while true {
			try await Task.sleep(until: quietSince + config.closeTimeout, clock: .continuous)
			guard let lastAcknowledgementAt, lastAcknowledgementAt > quietSince else { return .stalled }
			quietSince = lastAcknowledgementAt
		}
	}

	private func readAcknowledgements(over connection: DCCConnection) async throws -> Completion {
		var acknowledgements = DCCAcknowledgements(
			offset: config.resumeOffset,
			offeredSize: config.fileSize
		)
		while true {
			let (payload, complete) = try await connection.receive()
			if let payload {
				let acknowledged = acknowledgements.acknowledged
				acknowledgements.append(payload, submitted: submittedBytes)
				if acknowledgements.acknowledged > acknowledged {
					lastAcknowledgementAt = .now
				}
			}
			if acknowledgements.isComplete {
				return .acknowledged
			}
			if complete {
				/* A client that never acknowledges says it is done by closing. One
				 that does, and closes early, has not got the whole file: what was
				 submitted may never have left this Mac. */
				guard submittedBytes == config.fileSize, acknowledgements.hasUnderstoodWord == false,
				      acknowledgements.hasPartialWord == false
				else {
					throw DCCTransferError.closedByPeer
				}
				return .unacknowledged
			}
		}
	}

	private func sendBlocks(from file: DCCTransferFile, over connection: DCCConnection) async throws {
		var processedBytes = config.resumeOffset
		var pace = config.bytesPerSecond.map(DCCUploadPace.init(bytesPerSecond:))
		let blockSize = pace?.blockSize ?? DCCTransport.bufferSize
		var nextBlock: ContinuousClock.Instant?

		while processedBytes < config.fileSize {
			try Task.checkCancellation()
			if let nextBlock {
				try await Task.sleep(until: nextBlock, clock: .continuous)
			}

			let count = Int(min(UInt64(blockSize), config.fileSize - processedBytes))
			let chunk = try await file.read(at: processedBytes, count: count)
			try Task.checkCancellation()
			submittedBytes = processedBytes + UInt64(chunk.count)
			nextBlock = pace?.nextBlock(after: chunk.count, sentAt: .now)

			try await DCCTransport.withTimeout(config.sendTimeout, failingWith: .stalled) {
				try await connection.send(chunk)
			}

			processedBytes += UInt64(chunk.count)
			emit(.progress(processedBytes: processedBytes))
		}
	}

	// MARK: - Receiving

	private func receiveFile(over connection: DCCConnection) async throws -> Completion {
		guard let file else { throw DCCTransferError.fileUnwritable }
		/* What an earlier attempt left is only given up now that a peer is here
		 to send it all again. */
		if config.resumeOffset == 0 {
			try await file.truncate()
		}
		guard try await file.size() == config.resumeOffset else { throw DCCTransferError.fileUnwritable }

		var processedBytes = config.resumeOffset
		if processedBytes == config.fileSize {
			let acknowledgement = Self.acknowledgement(for: processedBytes)
			try await DCCTransport.withTimeout(config.sendTimeout, failingWith: .stalled) {
				try await connection.send(acknowledgement)
			}
			if connection.secureSession != nil {
				await awaitSenderClose(over: connection)
			}
		}

		while processedBytes < config.fileSize {
			try Task.checkCancellation()

			let (payload, isComplete) = try await DCCTransport.withTimeout(
				config.inactivityTimeout,
				failingWith: .stalled
			) {
				try await connection.receive()
			}

			if let payload, payload.isEmpty == false {
				let remaining = config.fileSize - processedBytes
				let overshot = UInt64(payload.count) > remaining
				let accepted = overshot ? Data(payload.prefix(Int(remaining))) : payload
				try await file.write(accepted, at: processedBytes)
				processedBytes += UInt64(accepted.count)

				/* The DCC acknowledgement is the receiver's running total, so
				 it goes out before the transfer is torn down for the excess. */
				let acknowledgement = Self.acknowledgement(for: processedBytes)
				try await DCCTransport.withTimeout(config.sendTimeout, failingWith: .stalled) {
					try await connection.send(acknowledgement)
				}
				emit(.progress(processedBytes: processedBytes))

				if overshot {
					throw DCCTransferError.oversizedTransfer
				}
			}

			if isComplete, processedBytes < config.fileSize {
				throw DCCTransferError.closedByPeer
			}
		}

		return try await .received(path: file.finish())
	}

	/** Holds a secure connection open until the sender closes it.

	 Under TLS 1.3 the dialling side finishes its handshake before the
	 listening side has read its certificate. A receiver with nothing left to
	 receive acknowledges at once, and closing straight after reaches a
	 listening sender mid-handshake, which fails a transfer that succeeded.
	 Every other receiver has waited for file bytes, which a sender only writes
	 once its handshake is done. The file is complete either way, so a sender
	 that never closes only delays the verdict by the grace period. */
	private func awaitSenderClose(over connection: DCCConnection) async {
		_ = try? await DCCTransport.withTimeout(config.closeTimeout, failingWith: .stalled) {
			while try await connection.receive().1 == false {}
		}
	}

	/// DCC acknowledges with the receiver's running total as a big-endian
	/// 32-bit count, which wraps for files past 4 GB.
	nonisolated static func acknowledgement(for byteCount: UInt64) -> Data { // nonisolated: pure
		let bytes = UInt32(truncatingIfNeeded: byteCount)

		return Data([
			UInt8(truncatingIfNeeded: bytes >> 24),
			UInt8(truncatingIfNeeded: bytes >> 16),
			UInt8(truncatingIfNeeded: bytes >> 8),
			UInt8(truncatingIfNeeded: bytes),
		])
	}
}
