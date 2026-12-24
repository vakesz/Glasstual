import Foundation
import Network
import Security

/// A synthetic client: what the self-tests connect to a loopback peer in place
/// of the application.
final class FixtureClient {
	let connection: NWConnection
	let maximumBytes: Int
	var received = Data()
	var ended = false
	var sendFinished = false
	var sendFailed = false

	init(port: NWEndpoint.Port, tls: Bool, trust: Bool, maximumBytes: Int = 65536) {
		self.maximumBytes = maximumBytes
		let options = tls ? NWProtocolTLS.Options() : nil
		if let options {
			// Only the self-test client opts into this fixture decision, never the app.
			sec_protocol_options_set_verify_block(options.securityProtocolOptions, { @Sendable _, _, complete in
				complete(trust)
			}, .global())
		}
		connection = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: options))
	}

	/// Every state the connection has been in, with the seconds since it
	/// started: what a connection that never became ready was doing.
	private(set) var states: [String] = []
	private var started = ContinuousClock.now

	func start() {
		started = .now
		connection.stateUpdateHandler = { [weak self] state in
			let moment = ContinuousClock.now
			Task { @MainActor in
				guard let self else { return }
				self.states.append(String(format: "%.1fs %@", (moment - self.started).inSeconds, "\(state)"))
			}
		}
		connection.start(queue: .main)
		receive()
	}

	func contains(_ marker: String) -> Bool {
		received.range(of: Data(marker.utf8)) != nil
	}

	func receive() {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
			Task { @MainActor in
				guard let self else { return }
				if let data {
					self.received.append(data)
				}
				self.ended = done || error != nil || self.received.count > self.maximumBytes
				if !self.ended {
					self.receive()
				}
			}
		}
	}

	func send(_ text: String, final: Bool = false) async throws {
		try await send(Data(text.utf8), final: final)
	}

	func send(_ data: Data, final: Bool = false) async throws {
		sendFinished = false
		sendFailed = false
		connection.send(content: data, contentContext: final ? .finalMessage : .defaultMessage,
		                isComplete: true, completion: .contentProcessed { [weak self] error in
		                	Task { @MainActor in
		                		self?.sendFailed = error != nil
		                		self?.sendFinished = true
		                	}
		                })
		try await Wait.until("self-test send", timeout: .seconds(8)) { self.sendFinished }
		guard !sendFailed else { throw HarnessFailure.assertion("Self-test send failed") }
	}
}
