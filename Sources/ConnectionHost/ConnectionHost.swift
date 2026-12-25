// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import os

/// One IRC connection, from the service's side.
///
/// The host owns the send queue, the flood-control window and the transport;
/// the transport hands it everything that happened through one `AsyncStream`,
/// so the ordering the client sees is the ordering the server produced.
///
/// It opens one connection and never another: the application gives every
/// attempt an XPC connection of its own, and so a host of its own.
actor ConnectionHost {
	enum Phase {
		/// Nothing has been asked for.
		case idle
		case connecting
		case connected
		/// The application closed the connection; its last event is on the way.
		case closing
		case finished
	}

	/// The client half of the connection. `RemoteConnectionClientProtocol`
	/// refines `Sendable`, which is what lets the proxy live in here.
	private(set) var client: (any RemoteConnectionClientProtocol)?

	private(set) var phase = Phase.idle
	private(set) var socket: ConnectionSocket?
	private var eventTask: Task<Void, Never>?

	// Sending; see `ConnectionHost+Sending.swift`.
	var sendQueue = ConnectionHostSendQueue()
	var writerTask: Task<Void, Never>?
	/// Wakes the writer when the flood-control window next has room. A
	/// `ContinuousClock` sleep, so it keeps time across system sleep and
	/// cancels cleanly; it exists only while enforced lines are waiting.
	var floodControlTask: Task<Void, Never>?
	var floodControlEnforced = false
	var floodControlWindow = FloodControlWindow(
		capacity: Int(ConnectionDefaults.floodControlMaximumMessages),
		interval: .seconds(Double(ConnectionDefaults.floodControlDelayInterval))
	)

	/** Keeps the process alive, and awake when the user asks for that, while
	 this connection is open.

	 `beginActivity` hands back a token that has to be ended exactly once, and
	 the process is shared by every connection: the last of them to end its own
	 is what lets the process nap or be terminated. */
	private var activity: (any NSObjectProtocol)?

	init(client: any RemoteConnectionClientProtocol) {
		self.client = client
	}

	/** The last chance to let go of what the process shares.

	 `detach()` is the ordinary path, but it is driven by the XPC connection's
	 handlers and a host released any other way would leave its activity held
	 for the life of the process. */
	isolated deinit {
		eventTask?.cancel()
		writerTask?.cancel()
		floodControlTask?.cancel()
		endActivity()
	}

	// MARK: - Open/Close

	func open(with config: ConnectionConfig) async {
		config.diagnostics?.record(.hostStarted)
		guard case .idle = phase else {
			ConnectionHostLog.connection.error("Cannot open a second connection on one host")
			/* A callback is the only answer the application ever gets, so the
			 refusal is one. */
			client?.didDisconnect(
				withError: ConnectionError.other(message: String(localized: .ConnectionErrors.connectionAlreadyOpen))
			)

			return
		}

		guard let client else {
			ConnectionHostLog.connection.error("Cannot open a connection before the client is known")

			return
		}

		let (events, continuation) = AsyncStream<SocketEvent>.makeStream(
			/* The transport reads no further until a read's lines are
			 acknowledged, which bounds what waits here. No event may be
			 dropped: they carry the lines and the end of the connection. */
			bufferingPolicy: .unbounded
		)
		let socket = ConnectionSocket(config: config, client: client, events: continuation)

		self.socket = socket
		phase = .connecting
		beginActivity(keepingAwake: config.keepsAppAwake)
		floodControlWindow = FloodControlWindow(
			capacity: Int(config.floodControlMaximumMessages),
			interval: .seconds(Double(config.floodControlDelayInterval))
		)

		/* Weak, so that a host nobody owns any more ends instead of reading from
		 the socket for the life of the process. */
		eventTask = Task { [weak self] in
			for await event in events {
				guard let self else { return }

				await handle(event)
			}
		}

		ConnectionHostLog.connection.debug("Opening connection \(socket.uniqueIdentifier, privacy: .public)...")

		/* `detach()` runs from the XPC interruption and invalidation handlers
		 rather than through the command queue, so its close can reach the
		 socket ahead of this. A socket closed first stays closed. */
		await socket.open()
	}

	/** Closes the connection. The transport answers with one last event, and
	 that event is what tells the client and lets the transport go. */
	func close() async {
		switch phase {
		case .idle:
			phase = .finished
		case .connecting, .connected:
			guard let socket else { return }
			phase = .closing

			ConnectionHostLog.connection.debug("Closing connection \(socket.uniqueIdentifier, privacy: .public)...")

			/* The transport learns that its owner closed it before the writer is
			 cancelled, so a write that the cancellation interrupts ends quietly
			 instead of reaching the client as the reason for the disconnect. */
			await socket.close()

			stopSending()
		case .closing, .finished:
			break
		}
	}

	/// The application owns the connection's lifetime; this runs from its
	/// interruption and invalidation handlers.
	func detach() async {
		ConnectionHostLog.connection.debug("Client connection ended")

		client = nil
		await close()

		endActivity()
	}

	// MARK: - Secure Connection Information

	func secureConnectionInformation() async -> SecureConnectionInformation {
		guard let socket else { return .none }

		return await socket.secureConnectionInformation()
	}

	// MARK: - App Nap and Sudden Termination

	/// Idle system sleep is allowed either way: a connection the user is not
	/// looking at is not a reason to keep the machine awake.
	private func beginActivity(keepingAwake: Bool) {
		activity = ProcessInfo.processInfo.beginActivity(
			options: keepingAwake ? .userInitiatedAllowingIdleSystemSleep : .suddenTerminationDisabled,
			reason: "An IRC connection is open"
		)
	}

	private func endActivity() {
		guard let activity else { return }

		ProcessInfo.processInfo.endActivity(activity)
		self.activity = nil
	}

	// MARK: - Transport Events

	private func handle(_ event: SocketEvent) {
		switch event {
		case let .willConnectToProxy(host, port):
			client?.willConnect(toProxy: host, port: port)
		case let .connected(host):
			guard case .connecting = phase else { return }
			phase = .connected
			client?.didConnect(toHost: host)
			startWriterIfNeeded()
		case let .secured(security):
			client?.didSecureConnection(
				withProtocolType: security.protocolVersion,
				cipherSuite: security.cipherSuite,
				leafCertificate: security.leafCertificate,
				assurance: security.assurance
			)
		case let .negotiatedSubprotocol(subprotocol):
			client?.didNegotiateWebSocketSubprotocol(subprotocol)
		case let .received(lines, acknowledged):
			/* The transport waits on the application's reply, not on this
			 loop: the forwarding returns at once, so the events behind these
			 lines are not held up while the application works through them. */
			guard let client else {
				acknowledged.finish()
				return
			}
			client.didReceive(lines) {
				acknowledged.finish()
			}
		case let .willSend(data):
			client?.willSend(data)
		case .didSend:
			client?.didSendData()
		case .closedReadStream:
			client?.didCloseReadStream()
		case let .disconnected(error):
			stopSending()

			client?.didDisconnect(withError: error.map { $0 as NSError })

			phase = .finished
			socket = nil
			eventTask = nil
		}
	}
}
