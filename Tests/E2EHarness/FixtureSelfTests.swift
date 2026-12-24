import Foundation
import Network

/// Safe without a GUI session: synthetic clients talk only to an in-process loopback peer.
enum FixtureSelfTests {
	/// Runs the pure protocol checks, then one synthetic client per mode.
	/// Prints one line per mode and returns whether all passed.
	static func run(corpora: URL, only: Set<String>? = nil) async -> Bool {
		do {
			try FixtureProtocolChecks.run()
		} catch {
			print("FAIL fixture protocol checks: \(error)")
			return false
		}
		var passed = true
		for mode in FixtureMode.allCases where only?.contains(mode.rawValue) ?? true {
			let start = ContinuousClock.now
			do {
				try await check(mode, corpora: corpora)
				print(String(format: "PASS fixture.%@ %.1fs", mode.rawValue, (ContinuousClock.now - start).inSeconds))
			} catch {
				passed = false
				print(String(format: "FAIL fixture.%@ %.1fs: %@", mode.rawValue, (ContinuousClock.now - start).inSeconds,
				             String(describing: error)))
			}
		}
		return passed
	}

	private static func check(_ mode: FixtureMode, corpora: URL) async throws {
		let peer = try LoopbackPeer(mode: mode, corpora: corpora, passiveDCC: mode.secureDCC)
		defer { peer.stop() }
		guard let port = try await NWEndpoint.Port(rawValue: peer.start()) else {
			throw HarnessFailure.assertion("Self-test port missing")
		}
		let attempts = mode == .tlsRejectRetry ? 2 : mode.rejectionCount + 1
		for attempt in 1 ... attempts {
			let rejectTLS = mode == .tlsRejectRetry && attempt == 1
			let client = FixtureClient(
				port: port,
				tls: mode.secured,
				trust: !rejectTLS,
				maximumBytes: mode == .burstResponsiveness ? 2 * 1024 * 1024 : 65536
			)
			defer { client.connection.cancel() }
			client.start()
			if mode == .tlsStall {
				try await wait(peer, "peer holds the ClientHello") { peer.evidence.tlsStalled }
				try await Task.sleep(for: .milliseconds(200))
				guard client.received.isEmpty else { throw HarnessFailure.assertion("Stall emitted bytes") }
				client.connection.cancel()
				break
			}
			if rejectTLS {
				try await wait(peer, "peer saw the rejected handshake close") { peer.evidence.tlsRejected }
				guard client.received.isEmpty else { throw HarnessFailure.assertion("Rejected TLS emitted IRC") }
				continue
			}
			try await connected(client, to: peer, attempt: "\(attempt) of \(attempts)")
			if mode.webSocket {
				try await FixtureExtensionChecks.webSocket(peer: peer, client: client)
				client.connection.cancel()
				continue
			}
			// Exercise line framing across writes as well as several commands in one write.
			if mode.scripted != nil {
				try await FixtureExtensionChecks.register(mode, peer: peer, client: client)
			} else {
				try await client.send("CAP LS ")
				try await client.send("302\r\n")
				try await wait(peer, "CAP LS reply") { client.contains(":e2e.local CAP * LS :\r\n") }
				try await client.send("NICK e2euser\r\nUSER e2euser 0 * :Synthetic E2E User\r\nCAP END\r\n")
			}
			if attempt <= mode.rejectionCount {
				try await wait(peer, "registration rejected") {
					client.contains("ERROR :E2E_REGISTRATION_REJECTED\r\n") && client.ended
				}
				continue
			}
			try await wait(peer, "welcome") { client.contains("E2E_TRANSCRIPT_READY\r\n") }
			try await client.send("PONG E2E_PING\r\n")
			if mode.messaging {
				try await client.send("JOIN #e2e\r\n")
				try await wait(peer, "channel ready") { client.contains("E2E_CHANNEL_READY\r\n") }
				try await client.send("PRIVMSG #e2e :E2E_TYPED_MESSAGE\r\n")
				try await wait(peer, "server reply") { client.contains("E2E_SERVER_REPLY\r\n") }
				try await client.send("PRIVMSG #e2e :fixture: E2E_TYPED_REPLY\r\n")
				try await wait(peer, "reply acknowledged") { client.contains("E2E_REPLY_ACK\r\n") }
			}
			if mode == .channelDenied {
				try await deniedJoinChecks(peer: peer, client: client)
			}
			if mode.scripted != nil {
				try await FixtureExtensionChecks.exchange(mode, peer: peer, client: client)
			}
			if mode.secureDCC {
				try await FixtureExtensionChecks.secureDCC(mode, peer: peer, client: client, corpora: corpora)
			} else if mode.interactive {
				try await interactiveChecks(mode: mode, peer: peer, client: client)
			}
			try await client.send("QUIT E2E_QUIT\r\n", final: true)
			try await wait(peer, "peer saw QUIT") { peer.evidence.quitSeen }
			client.connection.cancel()
		}
		// Every path out of the loop ends here, including the TLS stall break and
		// the rejection continues, so one wait covers the peer's observed end.
		try await wait(peer, "peer complete") { peer.evidence.complete }
	}

	/** Waits for the client's connection to come up.

	 A connection that is refused waits rather than failing, so a wait that
	 runs out says which states the connection went through and what the peer
	 saw of it. */
	private static func connected(_ client: FixtureClient, to peer: LoopbackPeer, attempt: String) async throws {
		do {
			try await wait(peer, "client connected") { client.connection.state == .ready }
		} catch let HarnessFailure.timeout(step) {
			throw HarnessFailure.timeout(
				"\(step); attempt \(attempt) is \(client.connection.state) after "
					+ "[\(client.states.joined(separator: ", "))] and the peer has accepted "
					+ "\(peer.evidence.connections) on port \(peer.port), \(peer.connectionState)"
			)
		}
	}

	/// `Wait.until` that fails at once when the peer recorded a violation.
	static func wait(
		_ peer: LoopbackPeer,
		_ description: String,
		_ condition: () throws -> Bool
	) async throws {
		try await Wait.until(description, timeout: .seconds(20)) {
			try peer.check()
			return try condition()
		}
	}

	private static func deniedJoinChecks(peer: LoopbackPeer, client: FixtureClient) async throws {
		try await client.send("JOIN #other\r\n")
		try await wait(peer, "other channel") { client.contains("E2E_OTHER_READY\r\n") }
		try await client.send("JOIN #retry\r\n")
		try await wait(peer, "denied JOIN") { client.contains("477 e2euser #retry :E2E_JOIN_DENIED") }
		try await client.send("PRIVMSG NickServ :IDENTIFY E2E_SYNTHETIC\r\n")
		try await wait(peer, "identified") { client.contains("E2E_IDENTIFIED_READY\r\n") }
		guard client.contains("900 e2euser"), client.contains("ACCOUNT e2eaccount"), client.contains("MODE e2euser :+r")
		else { throw HarnessFailure.assertion("Fixture identification signals missing") }
		try await client.send("JOIN #retry\r\n")
		try await wait(peer, "retry joined") { client.contains("E2E_RETRY_JOINED\r\n") }
	}

	private static func interactiveChecks(mode: FixtureMode, peer: LoopbackPeer, client: FixtureClient) async throws {
		if mode.usesChannel {
			try await client.send("JOIN #e2e\r\n")
			try await wait(peer, "channel ready") { client.contains("E2E_CHANNEL_READY\r\n") }
		}
		if mode == .burstResponsiveness {
			try await client.send("PRIVMSG fixture :E2E_BURST_START\r\n")
			for index in 1 ... InteractiveFixture.burstSwitches {
				try await client.send("PRIVMSG fixture :E2E_BURST_SWITCH_\(index)\r\n")
				try await wait(peer, "switch \(index) acknowledged") { client.contains("E2E_BURST_SWITCH_\(index)_ACK\r\n") }
			}
			try await wait(peer, "burst complete") { client.contains("E2E_BURST_END\r\n") && peer.evidence.burstComplete }
			let text = String(data: client.received, encoding: .utf8) ?? ""
			guard text.components(separatedBy: "E2E_BURST_MESSAGE_").count - 1 == 5000
			else { throw HarnessFailure.assertion("Burst message count mismatch") }
			let names = text.components(separatedBy: "\r\n").filter { $0.contains(" 353 ") }
				.flatMap { $0.components(separatedBy: " :").last?.split(separator: " ").map(String.init) ?? [] }
				.filter { $0.hasPrefix("member") }
			guard names.count == 10000,
			      Set(names).count == 10000 else { throw HarnessFailure.assertion("Burst NAMES count mismatch") }
		} else if mode.dcc, let dcc = peer.dcc {
			if mode == .xdccRequest {
				try await client.send("PRIVMSG fixture :XDCC SEND #1\r\n")
				try await wait(peer, "XDCC offer held") { peer.evidence.offerHeld }
				guard client.contains("DCC SEND") == false else {
					throw HarnessFailure.assertion("The XDCC offer went out before it was released")
				}
				try peer.releaseHeldOffer()
			} else {
				try await client.send("PRIVMSG fixture :E2E_DCC_OFFER\r\n")
			}
			try await wait(peer, "DCC offer") { client.contains("DCC SEND \(dcc.filename) 2130706433") }
			guard let port = NWEndpoint.Port(rawValue: dcc.port) else {
				throw HarnessFailure.assertion("DCC fixture port missing")
			}
			let receiver = FixtureClient(port: port, tls: false, trust: false, maximumBytes: DCCFixturePeer.size + 1)
			receiver.start()
			defer { receiver.connection.cancel() }
			let expected = mode == .dccCancel ? DCCFixturePeer.partialSize : DCCFixturePeer.size
			try await wait(peer, "DCC bytes") { receiver.received.count == expected }
			guard receiver.received == DCCFixturePeer.bytes.prefix(expected)
			else { throw HarnessFailure.assertion("DCC fixture bytes mismatch") }
			var acknowledgement = UInt32(expected).bigEndian
			try await receiver.send(withUnsafeBytes(of: &acknowledgement) { Data($0) })
			receiver.connection.cancel()
			try await wait(peer, "DCC peer complete") { dcc.outcome != nil }
			try await client.send("PRIVMSG fixture :E2E_DCC_DONE\r\n")
		}
	}
}
