// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a proxy is asked for: the configured name, never an address the host
/// resolved itself, and the credentials the user entered.
@Suite("Proxied connections over loopback", .serialized)
nonisolated struct ProxyLoopbackTests {
	/// A name no resolver answers for, so only the proxy can connect to it.
	private static let unresolvableHost = "irc.websocket.invalid"

	@Test("Through SOCKS5 the proxy is given the name, never a locally resolved address")
	@concurrent
	func socks5PassesTheHostname() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		let relay = LoopbackSOCKS5Relay(forwardingTo: port)
		let relayPort = try await relay.start()
		defer {
			Task {
				await relay.stop()
				await server.stop()
			}
		}

		let config = Self.config(port: port, proxy: .socks5, proxyPort: relayPort)
		try await ConnectionHostHarness.run(config) { harness in
			#expect(try await harness.untilNegotiated() == "text.ircv3.net")
			#expect(harness.log.contains { event in
				guard case let .willConnectToProxy(host, port) = event else { return false }
				return host == "127.0.0.1" && port == relayPort
			})
			#expect(await relay.requests == [.init(addressType: 0x03, host: Self.unresolvableHost, port: port)])
			#expect(try await LoopbackWebSocketFraming.header("Host", in: server.upgradeRequest()) == "\(Self.unresolvableHost):\(port)")

			try await server.send(LoopbackWebSocketFraming.text(":s 001 tester :through"))
			#expect(try await ConnectionHostHarness.strings(harness.lines(count: 1).lines) == [":s 001 tester :through"])
		}
	}

	@Test("A SOCKS5 user name is sent whether or not it has a password", arguments: ["", "secret"])
	@concurrent
	func socks5SendsCredentials(password: String) async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		let relay = LoopbackSOCKS5Relay(forwardingTo: port, requiringCredentials: true)
		let relayPort = try await relay.start()
		defer {
			Task {
				await relay.stop()
				await server.stop()
			}
		}

		var config = Self.config(port: port, proxy: .socks5, proxyPort: relayPort)
		config.proxyUsername = "tester"
		config.proxyPassword = password.isEmpty ? nil : password
		try await ConnectionHostHarness.run(config) { harness in
			_ = try await harness.untilNegotiated()
			#expect(await relay.credentials == [.init(username: "tester", password: password)])
		}
	}

	@Test("Through an HTTP CONNECT proxy the tunnel is requested for the configured name and port")
	@concurrent
	func httpConnectTunnels() async throws {
		let server = try LoopbackWebSocketServer(secure: false)
		let port = try await server.start()
		let relay = LoopbackHTTPConnectRelay(forwardingTo: port)
		let relayPort = try await relay.start()
		defer {
			Task {
				await relay.stop()
				await server.stop()
			}
		}

		let config = Self.config(port: port, proxy: .HTTP, proxyPort: relayPort)
		try await ConnectionHostHarness.run(config) { harness in
			let subprotocol = try await harness.untilNegotiated()
			#expect(subprotocol == "text.ircv3.net")
			#expect(await relay.requestLines == ["CONNECT \(Self.unresolvableHost):\(port) HTTP/1.1"])

			harness.send("NICK tester")
			#expect(try await ConnectionHostHarness.strings(server.frames(count: 1).map(\.payload)) == ["NICK tester"])
		}
	}

	private static func config(port: UInt16, proxy: ConnectionProxyKind, proxyPort: UInt16) -> ConnectionConfig {
		var config = ConnectionConfig.webSocket(port: port, address: unresolvableHost)
		config.proxyType = proxy
		config.proxyAddress = "127.0.0.1"
		config.proxyPort = proxyPort
		return config
	}
}
