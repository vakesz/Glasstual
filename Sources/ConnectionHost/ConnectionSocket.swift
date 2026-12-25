// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network
import os
import Security

/// The structured-concurrency Network.framework transport, as an actor.
///
/// The connection's establishment, reads, writes and lifetime are all async
/// operations. The actor owns the connection, line buffer and state;
/// what the host needs to know comes back through `events`, in wire order.
///
/// It opens once. Every one of them ends in a `disconnected` event, after which
/// it does nothing more.
actor ConnectionSocket {
	enum Phase: Equatable {
		case idle
		case connecting
		case connected
		case closing(wasConnected: Bool)
		case finished
	}

	/// Maximum bytes requested from the transport in a single read.
	static let maximumDataLength = 64 * 1024

	/** Maximum bytes buffered while waiting for a newline. A peer that never
	 sends one, or sends a longer line, is disconnected instead of growing memory.

	 Sized to the protocol: IRCv3 allows 8191 bytes of message tags, and the
	 application believes a `LINELEN` of at most 2040. 16 KiB holds both with
	 about 6 KiB to spare for a server or bouncer that sends a longer body than
	 it advertises, and matches the ceiling direct chats use. */
	static let maximumBufferedLineLength = 16 * 1024

	/// Seconds allowed for the transport to reach the ready state.
	static let connectTimeout: TimeInterval = 30

	/// Seconds the application is given to answer the certificate prompt. The
	/// reply block belongs to the other side of an XPC connection, so a
	/// dismissed panel or an interrupted connection can mean no answer ever
	/// arrives; the handshake must not wait on that forever.
	static let trustPromptTimeout: TimeInterval = 300

	nonisolated let config: ConnectionConfig
	nonisolated let uniqueIdentifier = UUID().uuidString

	/// The application, for the one question the transport has to ask mid
	/// handshake. `RemoteConnectionClientProtocol` refines `Sendable`, so the
	/// proxy is as usable from the TLS verify block as it is from the actor.
	nonisolated let client: any RemoteConnectionClientProtocol

	let events: AsyncStream<SocketEvent>.Continuation

	var phase = Phase.idle
	var dial = Dial.first

	/** The task that supervises this transport's dials.

	 A handshake that found no cipher suite in common ends the dial, not the
	 transport: the supervisor may have one more to run. So a close cancels
	 ``dialTask`` and this one keeps deciding, which is also why an owner's close
	 is told apart from the transport's own through ``closedByOwner``. */
	private var connectionTask: Task<Void, Never>?
	var dialTask: Task<ConnectionError?, Never>?
	/// The owner's close of an open WebSocket: the close frame, then the end of
	/// the dial.
	var gracefulCloseTask: Task<Void, Never>?
	private var connectTimeoutTask: Task<Void, Never>?
	var trustAnswer: AsyncStream<Bool>.Continuation?

	/// Whether the owner asked for this transport to close. A close it asked for
	/// is never answered by another dial.
	private(set) var closedByOwner = false

	init(
		config: ConnectionConfig,
		client: any RemoteConnectionClientProtocol,
		events: AsyncStream<SocketEvent>.Continuation
	) {
		self.config = config
		self.client = client
		self.events = events
	}

	// MARK: - Open/Close

	func open() {
		guard phase == .idle else { return }
		config.diagnostics?.record(.transportStarted)

		phase = .connecting

		scheduleConnectTimeout()

		connectionTask = Task { [weak self] in
			guard let self else { return }

			await runConnection()
		}
	}

	/// Begins closing at the owner's request. A transport that never dialled is
	/// finished at once, and stays that way.
	func close() {
		/* Recorded before anything else: a close asked for while the transport
		 was already ending its own dial still has to stop the legacy retry. */
		closedByOwner = true

		if phase == .idle {
			finish(with: nil)
		} else {
			endDial()
		}
	}

	/** Ends the dial in flight, recording why.

	 The transport's own failures arrive here. Whether one more dial follows is
	 ``runConnection()``'s decision; this stops the dial and nothing else. */
	func fail(with error: ConnectionError) {
		/* The first reason given is the one that caused the close. A failure
		 after a close began, or after the owner asked for one, is a consequence
		 of that close: the owner's close carries no error, and the write it
		 interrupts must not invent one. */
		if dial.failure == nil, isReasonForDisconnect(error) {
			dial.failure = error
		}

		endDial()
	}

	/// Whether `error` is why the connection is ending, rather than something
	/// its ending caused.
	func isReasonForDisconnect(_ error: any Error) -> Bool {
		DisconnectReason.records(error, closedByOwner: closedByOwner, disconnecting: isOpen == false)
	}

	/// Whether the connection is being made or is up, and nothing has ended it.
	var isOpen: Bool {
		phase == .connecting || phase == .connected
	}

	private func endDial() {
		guard isOpen else { return }

		let wasConnected = phase == .connected
		phase = .closing(wasConnected: wasConnected)

		cancelConnectTimeout()

		trustAnswer?.finish()
		trustAnswer = nil

		/* An open WebSocket the owner closes is told so first, so the server
		 sees a normal closure rather than a dropped connection. */
		if closedByOwner, wasConnected, dial.webSocket != nil, let connection = dial.connection {
			closeWebSocketGracefully(over: connection)
		} else {
			dialTask?.cancel()
		}
	}

	/// Reports the transport gone, with the reason its dials settled on.
	func finish(with error: ConnectionError?) {
		phase = .finished

		cancelConnectTimeout()
		gracefulCloseTask?.cancel()
		gracefulCloseTask = nil
		connectionTask = nil
		dial.connection = nil

		events.yield(.disconnected(error))

		/* Nothing follows a disconnect, so the host's event loop can end here
		 rather than waiting on a stream nobody will write to again. */
		events.finish()
	}

	// MARK: - Connect Timeout

	func scheduleConnectTimeout() {
		cancelConnectTimeout()
		let generation = dial.generation

		connectTimeoutTask = Task { [weak self] in
			try? await Task.sleep(for: .seconds(Self.connectTimeout), clock: .continuous)

			guard Task.isCancelled == false, let self else { return }

			await onConnectTimeout(generation: generation)
		}
	}

	func cancelConnectTimeout() {
		connectTimeoutTask?.cancel()
		connectTimeoutTask = nil
	}

	private func onConnectTimeout(generation: Int) {
		guard generation == dial.generation, phase == .connecting else { return }
		connectTimeoutTask = nil

		let identifier = uniqueIdentifier
		let timeout = Self.connectTimeout

		ConnectionHostLog.connection.error(
			"Connection \(identifier, privacy: .public) timed out after \(timeout, privacy: .public) seconds"
		)

		fail(with: .other(message: String(localized: .ConnectionErrors.connectionTimedOut)))
	}

	// MARK: - Secure Connection Information

	/// What the application shows in its certificate panels. The `SecTrust` the
	/// chain came from stayed in the verify block; this is all values.
	func secureConnectionInformation() -> SecureConnectionInformation {
		let metadata = tlsMetadata

		return SecureConnectionInformation(
			serverName: dial.trust == nil ? nil : config.serverAddress,
			protocolVersion: metadata.map(sec_protocol_metadata_get_negotiated_tls_protocol_version)
				?? tlsProtocolVersionUnknown,
			cipherSuite: metadata.map(sec_protocol_metadata_get_negotiated_tls_ciphersuite)
				?? tlsCipherSuiteUnknown,
			certificateChain: dial.trust?.certificateChain ?? [],
			trustFailureDescription: dial.trust?.failure.map(Self.description(of:))
		)
	}

	/// The TLS session's metadata, which Network.framework has only once the
	/// connection is up.
	var tlsMetadata: sec_protocol_metadata_t? {
		phase == .connected ? dial.connection?.tlsMetadata : nil
	}

	/// The address the connection reached. Asked for once it is up.
	var connectedHost: String? {
		guard phase == .connected, case let .hostPort(host, _)? = dial.connection?.remoteEndpoint else { return nil }

		return HostAddressText.text(for: host)
	}
}
