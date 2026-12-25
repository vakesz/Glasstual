// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network

/// A plain TCP listener on loopback that keeps everything the session wrote, in
/// the order the socket delivered it.
actor LoopbackTCPServer {
	private var listener: LoopbackListener?
	private var peer: NWConnection?
	private var received = Data()
	private var sawPeerClose = false
	private let readsTraffic: Bool
	private let arrivals = ArrivalGate()

	init(readsTraffic: Bool = true) {
		self.readsTraffic = readsTraffic
	}

	/// The port the listener settled on, once it is ready.
	func start() async throws -> UInt16 {
		let listener = try await LoopbackListener.start(using: .tcp) { [weak self] connection in
			Task { await self?.accept(connection) }
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		peer?.cancel()
		peer = nil
		listener?.stop()
	}

	func sendToClient(_ chunks: [Data], finishing: Bool = true) async throws {
		let peer = try await arrivals.wait(for: "the client's connection") { peer }
		for (index, chunk) in chunks.enumerated() {
			let final = finishing && index == chunks.count - 1
			try await LoopbackNetwork.send(chunk, context: final ? .finalMessage : .defaultMessage, on: peer)
			if final == false {
				try await Task.sleep(for: .milliseconds(1))
			}
		}
	}

	/// The complete lines received so far, terminators removed.
	var lines: [String] {
		let text = String(bytes: received, encoding: .utf8) ?? ""
		let components = text.components(separatedBy: "\r\n")

		/* The text after the last terminator is a line still arriving, or the
		 empty remainder after a complete one. Either way it is not a line. */
		return Array(components.dropLast())
	}

	/// Waits for `count` lines and returns what has arrived by then. It cannot
	/// say nothing else is on its way; ``lines(through:)`` can.
	func lines(waitingFor count: Int) async throws -> [String] {
		try await arrivals.wait(for: "\(count) lines") { lines.count >= count ? lines : nil }
	}

	/// Waits for the sentinel line and returns every line before it. The wire
	/// keeps order, so a line that arrived twice, or out of place, is in what
	/// comes back; nothing has to be waited out to see it.
	func lines(through sentinel: String) async throws -> [String] {
		try await arrivals.wait(for: "the line \(sentinel)") {
			lines.firstIndex(of: sentinel).map { Array(lines[..<$0]) }
		}
	}

	/// Waits for the client's side of the connection to go away.
	func waitForPeerClose() async throws {
		try await arrivals.wait(for: "the client to close its connection") { sawPeerClose ? () : nil }
	}

	private func accept(_ connection: NWConnection) {
		peer = connection
		arrivals.signal()

		connection.start(queue: .global())

		if readsTraffic {
			receiveNextChunk()
		}
	}

	private func receiveNextChunk() {
		guard let peer else { return }

		peer.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
			Task { await self?.received(content, isComplete: isComplete, failed: error != nil) }
		}
	}

	private func received(_ content: Data?, isComplete: Bool, failed: Bool) {
		if let content, content.isEmpty == false {
			received.append(content)
		}
		sawPeerClose = isComplete || failed
		arrivals.signal()

		if sawPeerClose == false {
			receiveNextChunk()
		}
	}
}
