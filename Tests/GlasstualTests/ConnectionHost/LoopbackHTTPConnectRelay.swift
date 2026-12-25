// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Network

/** An HTTP CONNECT proxy on loopback that records each request line and relays
 to the loopback port it was built with, whatever the requested name. */
actor LoopbackHTTPConnectRelay {
	private let targetPort: UInt16
	private var listener: LoopbackListener?
	private var connections: [NWConnection] = []

	private(set) var requestLines: [String] = []

	init(forwardingTo targetPort: UInt16) {
		self.targetPort = targetPort
	}

	func start() async throws -> UInt16 {
		let listener = try await LoopbackListener.start(using: .tcp) { [weak self] connection in
			Task { await self?.relay(connection) }
		}
		self.listener = listener
		return listener.port
	}

	func stop() {
		connections.forEach { $0.cancel() }
		connections.removeAll()
		listener?.stop()
	}

	private func relay(_ client: NWConnection) async {
		connections.append(client)

		do {
			try await LoopbackNetwork.start(client)

			var buffer = Data()
			var head: (head: String, remainder: Data)?
			while head == nil {
				try await buffer.append(LoopbackNetwork.receiveSome(from: client))
				head = LoopbackWebSocketFraming.requestHead(in: buffer)
			}

			guard let head, let requestLine = head.head.components(separatedBy: "\r\n").first else {
				throw LoopbackServerError.relayRefused
			}

			requestLines.append(requestLine)

			let upstream = try await LoopbackNetwork.connect(to: targetPort)
			connections.append(upstream)

			try await LoopbackNetwork.send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), on: client)
			if head.remainder.isEmpty == false {
				try await LoopbackNetwork.send(head.remainder, on: upstream)
			}

			LoopbackNetwork.pump(from: client, to: upstream)
			LoopbackNetwork.pump(from: upstream, to: client)
		} catch {
			client.cancel()
		}
	}
}
