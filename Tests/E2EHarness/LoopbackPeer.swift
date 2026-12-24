import Foundation
import Network
import Security

/** What the peer observed, read by scenarios and self-tests as it changes.
 Only synthetic values enter it; unexpected wire content never does. */
struct PeerEvidence {
	/// Connections accepted so far.
	var connections = 0
	/// IRC lines received over all connections.
	var linesReceived = 0
	/// The registration lines each attempt sent, by attempt number from 1.
	var registrations: [Int: String] = [:]
	var pongSeen = false
	var quitSeen = false
	var joined = false
	var messageSeen = false
	var replySeen = false
	/// Every phase the denied-JOIN fixture passed through, in order.
	var deniedJoinPhases: [DeniedJoinFixture.Phase] = []
	var interactionStage = 0
	/// What a scripted fixture saw, in its own words.
	var scripted: String?
	/// Whether an XDCC offer is written and waiting to be released.
	var offerHeld = false
	var tlsStalled = false
	var tlsRejected = false
	var stallClosed = false
	/// How the last connection ended: `QUIT and EOF` when the client quit cleanly.
	var disconnect: String?
	/// The numbered batches sent so far, without the filler after them.
	var burstBatches = 0
	var burstComplete = false
	/// Set when the client's final connection has closed and nothing is pending.
	var complete = false
	/// The verb and first parameter of the last lines received, for diagnostics.
	var recent: [String] = []
}

/** The scripted IRC server a scenario points the application at, in the
 harness's own process.

 Network callbacks hand their events to the main actor, which owns the peer's
 state. A protocol violation is recorded as ``failure`` and stops the peer
 answering; scenarios check it on every wait.

 Every listener and connection in the harness delivers on the main queue. A
 connection applies its state changes on the queue it is started with, and
 the waits here read `state`: on a concurrent queue two changes are applied
 at once, `ready` can be overwritten by the `preparing` before it, and a wait
 on a connection that is up times out. One serial queue also hands the events
 to the main actor in the order they happened. */
final class LoopbackPeer {
	let mode: FixtureMode
	private let listener: NWListener
	private var connection: NWConnection?
	private var pending = Data()
	/// The WebSocket layer of the current connection, for the modes that use one.
	private var webSocket: WebSocketFixture?
	private var dccDials = 0
	private var state: FixtureProtocol
	private var burstTask: Task<Void, Never>?
	/// Counts the reader's switches for the burst, which runs off the main actor.
	private let burstSwitches = ChangeSignal()
	private(set) var dcc: DCCFixturePeer?
	private let usesPassiveDCC: Bool
	private let corpora: URL
	private(set) var evidence = PeerEvidence()
	private(set) var failure: (any Error)?
	private(set) var port: UInt16 = 0
	private var listeningSince = ContinuousClock.now
	private var acceptedAt = ContinuousClock.now

	init(mode: FixtureMode, corpora: URL, passiveDCC: Bool = false) throws {
		self.mode = mode
		usesPassiveDCC = passiveDCC
		self.corpora = corpora
		state = FixtureProtocol(mode: mode, attempt: 1)
		let tls: NWProtocolTLS.Options?
		if mode.secured, mode != .tlsStall {
			let options = NWProtocolTLS.Options()
			try sec_protocol_options_set_local_identity(options.securityProtocolOptions, Self.identity(corpora: corpora))
			tls = options
		} else {
			tls = nil
		}
		let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
		parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
		listener = try NWListener(using: parameters)
	}

	/// The throwaway loopback identity in `Tests/Corpora/TLS`, imported in memory.
	/// `named` picks another of the corpus identities, for a peer that has to
	/// present a different certificate.
	static func identity(corpora: URL, named name: String = "LoopbackTestIdentity") throws -> sec_identity_t {
		let data = try Data(contentsOf: corpora.appendingPathComponent("TLS/\(name).p12"))
		let options: [String: Any] = [
			kSecImportExportPassphrase as String: "glasstual",
			kSecImportToMemoryOnly as String: true,
		]
		var imported: CFArray?
		guard SecPKCS12Import(data as CFData, options as CFDictionary, &imported) == errSecSuccess,
		      let items = imported as? [[String: Any]],
		      let value = items.first?[kSecImportItemIdentity as String],
		      let identity: SecIdentity = cast(value), let result = sec_identity_create(identity)
		else { throw HarnessFailure.setup("Cannot import the in-memory loopback identity") }
		return result
	}

	private static func cast<Value>(_ value: Any) -> Value? {
		value as? Value
	}

	/// Starts listening and returns the port.
	func start() async throws -> UInt16 {
		if mode.dcc {
			let tls = try mode.secureDCC ? DCCFixtureTLS(corpora: corpora, rotatesCertificate: mode == .dccSecureChanged) : nil
			let dcc = DCCFixturePeer(cancel: mode == .dccCancel, transfers: mode.dccTransfers, tls: tls, chat: mode.directChat)
			self.dcc = dcc
			_ = try await dcc.start()
		}
		listener.newConnectionHandler = { [weak self] connection in
			let arrival = ContinuousClock.now
			Task { @MainActor in self?.accept(connection, arrival: arrival) }
		}
		listener.start(queue: .main)
		try await Wait.until("loopback listener ready", timeout: .seconds(10)) { self.listener.state == .ready }
		guard let port = listener.port?.rawValue else { throw HarnessFailure.setup("Loopback port missing") }
		self.port = port
		listeningSince = .now
		return port
	}

	func stop() {
		burstTask?.cancel()
		dcc?.stop()
		connection?.cancel()
		listener.cancel()
	}

	/// The state of the connection the peer holds, for a diagnostic.
	var connectionState: String {
		connection.map { "its connection is \($0.state)" } ?? "which it no longer holds"
	}

	/// Throws the first protocol violation the peer or its DCC side recorded.
	func check() throws {
		if let failure {
			throw failure
		}
		if let failure = dcc?.failure {
			throw failure
		}
	}

	private func accept(_ peer: NWConnection, arrival: ContinuousClock.Instant) {
		guard connection == nil, !evidence.complete else {
			let stranger = strangerDescription(peer, arrival: arrival)
			peer.cancel()
			record(HarnessFailure.assertion(stranger))
			return
		}
		evidence.connections += 1
		acceptedAt = arrival
		connection = peer
		pending = Data()
		webSocket = mode.webSocket ? WebSocketFixture() : nil
		let interaction = mode.interactive ? InteractiveFixture(
			mode: mode,
			dccPort: dcc?.port ?? 0,
			usesPassiveDCC: usesPassiveDCC,
			dccFilenames: dcc?.filenames ?? ["e2e-transfer.bin"]
		) : nil
		state = FixtureProtocol(mode: mode, attempt: evidence.connections, interaction: interaction)
		peer.stateUpdateHandler = { [weak self] status in
			Task { @MainActor in
				guard let self, self.connection === peer else { return }
				if case .failed = status {
					self.ended(peer, transportFailure: true)
				}
			}
		}
		peer.start(queue: .main)
		receive(peer)
	}

	/** What is known about a connection the fixture did not expect.

	 The port is the kernel's choice and loopback is open to every process, so
	 the question a failure leaves is who dialled: the address and the owning
	 process answer it, and the times say what the fixture was doing. Nothing
	 the stranger sent is read. */
	private func strangerDescription(_ peer: NWConnection, arrival: ContinuousClock.Instant) -> String {
		var remote = "an unknown address"
		var owner = "its process could not be identified"
		if case let .hostPort(host, remotePort) = peer.endpoint {
			remote = "\(host):\(remotePort.rawValue)"
			if let process = SocketOwner.process(localPort: remotePort.rawValue, remotePort: port) {
				let ours = process.identifier == ProcessInfo.processInfo.processIdentifier
				owner = "opened by \(ours ? "this harness" : "another process"), \(process.name) pid \(process.identifier)"
			} else {
				owner = "no process of this user still holds it"
			}
		}
		let kind = connection == nil ? "extra connection after the fixture completed" : "concurrent connection"
		let current = connection == nil ? "" : String(
			format: ", %.1fs after connection %d was accepted", (arrival - acceptedAt).inSeconds, evidence.connections
		)
		return String(
			format: "Unexpected %@ from %@ to port %d (%@), %.1fs after the listener started%@; "
				+ "%d lines received, burst batches %d, handled %.3fs after it arrived",
			kind, remote, Int(port), owner, (arrival - listeningSince).inSeconds, current,
			evidence.linesReceived, evidence.burstBatches, (ContinuousClock.now - arrival).inSeconds
		)
	}

	private func receive(_ peer: NWConnection) {
		peer.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
			Task { @MainActor in
				guard let self, self.connection === peer, self.failure == nil else { return }
				do {
					if let data, !data.isEmpty {
						if self.mode == .tlsStall {
							// Consume but never answer the ClientHello.
							self.evidence.tlsStalled = true
						} else {
							try self.received(data, on: peer)
						}
					}
					guard self.connection === peer else { return }
					if done || error != nil {
						self.ended(peer, transportFailure: error != nil)
					} else {
						self.receive(peer)
					}
				} catch { self.record(error) }
			}
		}
	}

	private func received(_ data: Data, on peer: NWConnection) throws {
		if var socket = webSocket {
			let output = try socket.receive(data)
			webSocket = socket
			if output.reply.isEmpty == false {
				write(output.reply, on: peer)
			}
			for line in output.lines {
				try received(line, on: peer)
			}
			return
		}
		pending.append(data)
		guard pending.count <= 65536 else { throw HarnessFailure.assertion("Oversized IRC input") }
		while let range = pending.range(of: Data("\r\n".utf8)) {
			guard let line = String(data: pending[..<range.lowerBound], encoding: .utf8) else {
				throw HarnessFailure.assertion("Non-UTF8 IRC input")
			}
			pending.removeSubrange(..<range.upperBound)
			try received(line, on: peer)
		}
	}

	private func received(_ line: String, on peer: NWConnection) throws {
		evidence.linesReceived += 1
		evidence.recent = Array((evidence.recent + [line.split(separator: " ").prefix(2).joined(separator: " ")])
			.suffix(12))
		if line == "PRIVMSG fixture :E2E_DCC_DONE", dcc?.complete != true {
			throw HarnessFailure.assertion("DCC completion command preceded actual transfer closure")
		}
		if line == "PRIVMSG fixture :E2E_DCC_OFFER_AGAIN", dcc?.outcome == nil {
			throw HarnessFailure.assertion("A second DCC offer was asked for before the first transfer ended")
		}
		let responses = try state.receive(line)
		if line == "PRIVMSG fixture :E2E_BURST_START" {
			startBurst(on: peer)
		} else if line.hasPrefix("PRIVMSG fixture :E2E_BURST_SWITCH_") {
			burstSwitches.notify()
		}
		send(responses, on: peer)
		observe()
		if let ports = state.interaction?.dccListeningPorts, ports.count > dccDials {
			dccDials = ports.count
			dcc?.connect(to: ports[ports.count - 1])
		}
	}

	/// Sends the XDCC offer the fixture wrote when the pack was asked for.
	func releaseHeldOffer() throws {
		guard let offer = state.interaction?.heldOffer, let connection else {
			throw HarnessFailure.assertion("No XDCC offer is waiting to be released")
		}
		send([offer], on: connection)
	}

	/// Writes bytes that are not an IRC line: the WebSocket upgrade and control frames.
	private func write(_ data: Data, on peer: NWConnection) {
		peer.send(content: data, completion: .contentProcessed { [weak self] error in
			Task { @MainActor in
				// A client may drop the connection once its own close frame is out.
				if error != nil, self?.webSocket?.closeReceived != true {
					self?.record(HarnessFailure.assertion("Fixture send failed"))
				}
			}
		})
	}

	private func send(_ responses: [String], on peer: NWConnection) {
		for response in responses {
			let content = webSocket == nil ? Data((response + "\r\n").utf8) : WebSocketFixture.frame(response)
			peer.send(content: content, completion: .contentProcessed { [weak self] error in
				Task { @MainActor in
					guard let self else { return }
					if error != nil {
						self.record(HarnessFailure.assertion("Fixture send failed"))
					}
					if response == "ERROR :E2E_REGISTRATION_REJECTED" {
						peer.cancel()
						if self.connection === peer {
							self.connection = nil
						}
					}
				}
			})
		}
	}

	/// Copies what the protocol state has seen into the evidence.
	private func observe() {
		if state.registrationIndex == FixtureProtocol.registration.count {
			evidence.registrations[evidence.connections] = FixtureProtocol.registration.compactMap(\.first)
				.joined(separator: "; ")
		}
		evidence.pongSeen = evidence.pongSeen || state.pongSeen
		evidence.quitSeen = evidence.quitSeen || state.quitSeen
		evidence.joined = evidence.joined || state.joined
		evidence.messageSeen = evidence.messageSeen || state.messageSeen
		evidence.replySeen = evidence.replySeen || state.replySeen
		if let phase = state.deniedJoin?.phase, evidence.deniedJoinPhases.last != phase {
			evidence.deniedJoinPhases.append(phase)
		}
		if let interaction = state.interaction {
			evidence.interactionStage = interaction.stage
		}
		if let scripted = state.scripted {
			evidence.scripted = scripted.evidence
		}
		evidence.offerHeld = state.interaction?.heldOffer != nil
	}

	/** Sends the burst at its own pace, off the main actor: the harness's
	 Accessibility reads must not slow the server down.

	 The numbered batches come first. Filler then keeps the channel busy until
	 the reader has made every switch, however long this machine takes over
	 them, and the closing lines end it. */
	private func startBurst(on peer: NWConnection) {
		let switches = burstSwitches
		let send: @Sendable ([String]) -> Void = { [weak self] lines in
			for line in lines {
				peer.send(content: Data((line + "\r\n").utf8), completion: .contentProcessed { error in
					if error != nil {
						Task { @MainActor in self?.record(HarnessFailure.assertion("Burst send failed")) }
					}
				})
			}
		}
		burstTask = Task.detached { [weak self] in
			for index in 0 ..< 100 {
				guard Task.isCancelled == false else { return }
				send(InteractiveFixture.burstBatch(index))
				Task { @MainActor in self?.evidence.burstBatches = index + 1 }
				try? await Task.sleep(for: .milliseconds(150))
			}
			var filler = 0
			while switches.generation < InteractiveFixture.burstSwitches {
				guard Task.isCancelled == false else { return }
				guard filler < InteractiveFixture.burstFillerLimit else {
					Task { @MainActor in
						self?.record(HarnessFailure.assertion("The burst ran out of filler before the reader's last switch"))
					}
					return
				}
				send(InteractiveFixture.burstFiller(filler))
				filler += 1
				try? await Task.sleep(for: .milliseconds(150))
			}
			send(InteractiveFixture.burstEnd())
			Task { @MainActor in self?.evidence.burstComplete = true }
		}
	}

	private func ended(_ peer: NWConnection, transportFailure: Bool) {
		do {
			if mode == .tlsRejectRetry, evidence.connections == 1 {
				guard state.registrationIndex == 0, pending.isEmpty, evidence.linesReceived == 0 else {
					throw HarnessFailure.assertion("Rejected TLS delivered application data")
				}
				evidence.tlsRejected = true
			} else if mode == .tlsStall {
				guard evidence.tlsStalled else { throw HarnessFailure.assertion("Stall did not receive ClientHello") }
				evidence.stallClosed = true
				evidence.complete = true
			} else {
				/* RFC 6455 lets a client drop the connection once its close frame
				 is out, which a peer still writing its answer sees as a reset. */
				guard !transportFailure || webSocket?.closeReceived == true else {
					throw HarnessFailure.assertion("Transport failed instead of clean EOF")
				}
				if let webSocket {
					guard webSocket.closeReceived, webSocket.isDrained else {
						throw HarnessFailure.assertion("The WebSocket ended without a close frame")
					}
				}
				try state.eof(pending: pending)
				evidence.disconnect = "QUIT and EOF"
				evidence.complete = true
			}
			connection = nil
			peer.cancel()
		} catch { record(error) }
	}

	private func record(_ error: any Error) {
		if failure == nil {
			failure = error
		}
	}
}
