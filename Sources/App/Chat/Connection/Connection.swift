// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import IRCProtocol
import os

private nonisolated let connectionLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "Connection"
)

/** One attempt to reach a server, and the connection it became.

 Owned by `ServerSession` on the main actor. The connection host's callbacks
 arrive on an NSXPC queue and are forwarded through `events`, which the main
 actor drains in order; nothing else on this type is touched off-main.

 It opens once: the session makes a new one for every attempt. */
final class Connection {
	enum Phase: Equatable {
		case idle
		case connecting
		case connected(secured: Bool)
		/// A close is on its way to the host. `from` is what had been reached,
		/// which stays true of the connection until the host answers.
		case closing(from: Progress)
		case terminated
	}

	/// How far a connection got.
	enum Progress: Equatable {
		case connecting
		case connected(secured: Bool)
	}

	private(set) weak var session: ServerSession?
	private(set) var config: ConnectionConfig
	private(set) var phase = Phase.idle
	/// How a WebSocket connection frames its lines, once the upgrade said;
	/// nil on a stream connection and before the upgrade.
	var webSocketFraming: WebSocketFraming?
	/// SHA-256 of the DER of the certificate the server presented, once TLS is up.
	private(set) var peerCertificateFingerprint: Data?
	/// Why the host let the server's certificate stand.
	private var peerCertificateAssurance: PeerCertificateAssurance?

	private(set) var EOFReceived = false
	private(set) var connectedAddress: String?
	let uniqueIdentifier = UUID().uuidString

	/** The longest line this server carries, CR LF included.

	 `LINELEN` as 005 advertised it, and the RFC's 512 until one does.
	 Everything upstream already sizes its text from the same figure; this is
	 where the assembled line is measured against it. */
	var maximumLineLength = ProtocolLimits.maximumBodyLength + ProtocolLimits.lineTerminatorLength

	/// The host's callbacks, in arrival order, on their way to the main actor.
	let events: AsyncStream<ConnectionEvent>
	let eventContinuation: AsyncStream<ConnectionEvent>.Continuation
	private let clientShim: ConnectionClientShim
	private let closeClock: TimerClock
	private let diagnostics: ConnectionDiagnostics
	private let recordTermination: (ConnectionTermination) -> Void
	let makeService: () -> NSXPCConnection
	var serviceConnection: NSXPCConnection?
	/// The read being handed to the session, while one is.
	var receiveTask: Task<Void, Never>?
	private var closeDeadlineTask: Task<Void, Never>?
	private var localCloseRequested = false
	var pendingStartupEvent: ConnectionDiagnostics.Event?
	var recordedFirstJoin = false

	/// The object exported to the connection host, and the seam tests drive
	/// callbacks through without a live service.
	var callbackReceiver: any RemoteConnectionClientProtocol {
		clientShim
	}

	/// Only this connection may finish or dismiss its pending certificate prompt.
	var certificateTrustRequest: CertificateTrustRequest?

	convenience init(config: ConnectionConfig, onSession session: ServerSession) {
		self.init(config: config, onSession: session, closeClock: .continuous)
	}

	init(
		config: ConnectionConfig,
		onSession session: ServerSession,
		closeClock: TimerClock,
		recordTermination: @escaping (ConnectionTermination) -> Void = { $0.record() },
		makeService: @escaping () -> NSXPCConnection = {
			NSXPCConnection(serviceName: "com.vakesz.glasstual.IRCConnectionHost")
		}
	) {
		self.closeClock = closeClock
		diagnostics = config.diagnostics ?? ConnectionDiagnostics()
		self.recordTermination = recordTermination
		self.makeService = makeService
		self.session = session
		self.config = config
		(events, eventContinuation) = AsyncStream.makeStream()
		clientShim = ConnectionClientShim(events: eventContinuation)
		startDeliveringEvents()
	}

	isolated deinit {
		certificateTrustRequest?.cancel()
		closeDeadlineTask?.cancel()
		serviceConnection?.invalidate()
		eventContinuation.finish()
	}

	// MARK: - State

	/// How far the connection got, whether or not it is closing; nil before it
	/// was opened and once it ended.
	private var progress: Progress? {
		switch phase {
		case .idle, .terminated: nil
		case .connecting: .connecting
		case let .connected(secured): .connected(secured: secured)
		case let .closing(from): from
		}
	}

	var isConnecting: Bool {
		progress == .connecting
	}

	var isConnected: Bool {
		if case .connected = progress {
			true
		} else {
			false
		}
	}

	var isSecured: Bool {
		progress == .connected(secured: true)
	}

	var isDisconnecting: Bool {
		if case .closing = phase {
			true
		} else {
			false
		}
	}

	/// Whether the disconnect has already been reported.
	var terminal: Bool {
		phase == .terminated
	}

	var isConnectedWithClientSideCertificate: Bool {
		isSecured && config.identityClientSideCertificate != nil
	}

	/// How far the server's certificate can be relied on, or nil before TLS is up.
	var certificateAssurance: PeerCertificateAssurance? {
		isSecured ? peerCertificateAssurance : nil
	}

	/// Whether TLS is established *and* the server's chain validated on its own.
	///
	/// Distinct from ``isSecured``, which is also true when the user accepted
	/// the certificate or the connection is configured to skip chain
	/// validation. Anything that outlives the connection — an STS policy, for
	/// instance — has to key on this instead.
	var isSecuredWithValidatedCertificate: Bool {
		certificateAssurance == .validated
	}

	func noteConnected(to host: String?) {
		connectedAddress = host
		phase = .connected(secured: isSecured)
	}

	func noteSecured(leafCertificate: Data?, assurance: PeerCertificateAssurance) {
		peerCertificateFingerprint = leafCertificate.map(ServerTrustEvaluation.fingerprint(ofCertificate:))
		peerCertificateAssurance = assurance
		phase = .connected(secured: true)
	}

	func noteReadStreamClosed() {
		EOFReceived = true
	}

	// MARK: - Open and close

	func open() {
		guard phase == .idle, let session, session.canContinueConnecting else { return }
		config.diagnostics?.record(.serviceRequested)
		config.keepsAppAwake = session.environment.settings.appSleepDisabled
		applySavedApproval(from: session.environment.services.serverApprovals)
		warmProcessIfNeeded()
		phase = .connecting
		let events = eventContinuation
		guard let proxy = remoteObjectProxy(errorHandler: { events.yield(.serviceFailed($0)) }) else {
			handleServiceInvalidation(trigger: .serviceFailure)
			return
		}
		// Validate the XPC envelope locally so a coding failure retries promptly
		// instead of waiting for the reconnect timer.
		let envelope = ConnectionConfigEnvelope(config: config)
		guard ConnectionConfigEnvelope.roundTrip(envelope) != nil else {
			handleServiceInvalidation(trigger: .serviceFailure)
			return
		}
		proxy.open(with: envelope)
	}

	/// What the user agreed to for this server before, added to what they agreed
	/// to for this attempt. Strict transport security leaves nothing for them to
	/// agree to.
	private func applySavedApproval(from store: ServerApprovalStore) {
		guard config.connectionRequiresTrustedCertificate == false else {
			config.allowsLegacyCipherSuites = false
			return
		}
		guard let approval = store.approval(forHost: config.serverAddress, port: config.serverPort) else { return }
		config.acceptedCertificateFingerprint = approval.certificateFingerprint
		if approval.allowsLegacyCipherSuites {
			config.allowsLegacyCipherSuites = true
		}
	}

	func close() {
		guard terminal == false, isDisconnecting == false else { return }
		beginCloseDeadline()
		cancelCertificateTrustRequest()

		if let progress {
			phase = .closing(from: progress)
			remoteObjectProxy()?.close()
		} else {
			didDisconnect(with: nil, trigger: .localClose)
		}
	}

	/// QUIT starts this before its two-second grace period, keeping the total at five seconds.
	func beginCloseDeadline() {
		guard terminal == false, closeDeadlineTask == nil else { return }
		localCloseRequested = true
		closeDeadlineTask = Task { [weak self, closeClock] in
			await closeClock.wait(5)
			guard Task.isCancelled == false, let self else { return }
			connectionLogger.error("IRC connection did not close within five seconds; invalidating service")
			didDisconnect(with: nil, trigger: .closeDeadline)
		}
	}

	func didDisconnect(with error: Error?, trigger: ConnectionTermination.Trigger) {
		guard terminal == false else { return }
		let reached = terminationPhase
		phase = .terminated
		let nsError = error as NSError?
		recordTermination(ConnectionTermination(
			attemptIdentifier: diagnostics.identifier,
			elapsed: ProcessInfo.processInfo.systemUptime - diagnostics.requestedAt,
			trigger: trigger,
			phase: reached,
			localCloseRequested: localCloseRequested,
			receivedEOF: EOFReceived,
			disconnectMode: .effective(
				configured: session?.disconnectType ?? .normal,
				errorDomain: nsError?.domain,
				errorCode: nsError?.code
			),
			errorDomain: nsError?.domain,
			errorCode: nsError?.code
		))
		closeDeadlineTask?.cancel()
		closeDeadlineTask = nil
		invalidateProcess()
		cancelCertificateTrustRequest()
		if session?.socket === self {
			session?.connectionDidDisconnect(error: error)
		}
		/* A read waiting on the renderer would keep this connection alive until
		 the backlog drained. It returns at its next check and is acknowledged
		 like any other. */
		receiveTask?.cancel()
		/* Finished rather than cancelled: cancelling ends the loop at once and
		 drops what is still buffered, and the host is waiting on the reply a
		 `didReceive` carries while the trust prompt waits on its answer. What
		 is left is handled as terminal events, which answer and do nothing else. */
		eventContinuation.finish()
	}

	private var terminationPhase: ConnectionTermination.Phase {
		if recordedFirstJoin {
			return .joined
		}
		if session?.isLoggedIn == true {
			return session?.startup.authentication == .confirmed ? .authenticated : .registered
		}
		switch progress {
		case .connected(secured: true): return .secured
		case .connected(secured: false): return .connected
		case .connecting: return .connecting
		case nil: return .requested
		}
	}
}
