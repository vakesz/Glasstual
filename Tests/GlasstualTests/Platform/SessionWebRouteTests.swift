// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Network
import Testing

/** A web request made for a session goes the way that session's connection is
 configured to go, so a proxy chosen to hide the reader's address is not
 undone by a link, a network icon or an upload. */
@MainActor
@Suite("Session web route")
struct SessionWebRouteTests {
	private static func route(
		_ type: ConnectionProxyKind,
		address: String? = "proxy.example.org",
		port: UInt16 = 1080,
		username: String? = nil,
		password: String? = "secret"
	) -> SessionWebRoute {
		SessionWebRoute(proxyKind: type, address: address, port: port, username: username, password: password)
	}

	@Test("No proxy and the system proxy leave the route to URLSession", arguments: [
		ConnectionProxyKind.none, .automatic,
	])
	func systemRoutes(type: ConnectionProxyKind) async throws {
		let route = Self.route(type)

		#expect(route == .system)
		#expect(route.resolvesNamesLocally)
		#expect(try await route.proxy(torPort: { nil }) == nil)
	}

	@Test(
		"Tor goes to whichever port Tor listens on and never carries a credential",
		arguments: [9150, 9050] as [UInt16]
	)
	func torRoute(port: UInt16) async throws {
		let route = Self.route(.tor, address: "elsewhere.example.org", port: 1, username: "user")

		#expect(route == .tor)
		#expect(route.resolvesNamesLocally == false)
		#expect(try await route.proxy(torPort: { port }) == .init(kind: .socks5, host: "127.0.0.1", port: port))
	}

	@Test("A proxy that cannot be reached is never gone around", arguments: [SessionWebRoute.tor, .unavailable])
	func unreachableProxyFailsClosed(route: SessionWebRoute) async {
		await #expect(throws: SessionWebRoute.ProxyUnavailable()) {
			try await route.proxy(torPort: { nil })
		}
	}

	@Test("SOCKS and HTTP proxies carry their address, port and credential", arguments: [
		(ConnectionProxyKind.socks5, SessionWebRoute.ProxyKind.socks5),
		(.HTTP, .httpConnect),
	])
	func configuredProxyRoutes(type: ConnectionProxyKind, kind: SessionWebRoute.ProxyKind) {
		let route = Self.route(type, port: 3128, username: "user")

		#expect(route == .proxy(.init(
			kind: kind, host: "proxy.example.org", port: 3128, username: "user", password: "secret"
		)))
		#expect(route.resolvesNamesLocally == false)
	}

	private nonisolated static let partialCredentials: [(String?, String?)] = [
		(nil, "secret"), ("", "secret"), ("user", nil), ("user", ""),
	]

	@Test("A credential is applied only when both its halves are there", arguments: partialCredentials)
	func partialCredentialIsDropped(username: String?, password: String?) {
		let route = Self.route(.socks5, username: username, password: password)

		#expect(route == .proxy(.init(kind: .socks5, host: "proxy.example.org", port: 1080)))
	}

	@Test("A SOCKS or HTTP proxy with no address fails closed", arguments: [
		(ConnectionProxyKind.socks5, String?.none), (.socks5, ""), (.HTTP, nil), (.HTTP, ""),
	])
	func missingAddressIsUnavailable(type: ConnectionProxyKind, address: String?) {
		#expect(Self.route(type, address: address, password: nil) == .unavailable)
	}

	@Test("A session's route reads the proxy password the session holds")
	func sessionRouteUsesSessionCredentials() {
		var config = ServerConfig()
		config.proxyType = .HTTP
		config.proxyAddress = "proxy.example.org"
		config.proxyPort = 1080
		config.proxyUsername = "user"
		config.pendingProxyPassword = .set("pending")
		let session = ServerSession(config: config)

		#expect(SessionWebRoute(session: session) == .proxy(.init(
			kind: .httpConnect, host: "proxy.example.org", port: 1080, username: "user", password: "pending"
		)))
	}

	@Test("A proxied session configuration names the proxy, never fails over and keeps nothing")
	func proxiedConfiguration() async throws {
		let configuration = try await SessionWebRoute.privateConfiguration(
			through: Self.route(.socks5, username: "user").proxy(), idleTimeout: 30, totalTimeout: 60
		)
		let proxy = try #require(configuration.proxyConfigurations.first)

		#expect(configuration.proxyConfigurations.count == 1)
		#expect(proxy.allowFailover == false)
		#expect(configuration.urlCache == nil)
		#expect(configuration.httpCookieStorage == nil)
		#expect(configuration.urlCredentialStorage == nil)
		#expect(configuration.timeoutIntervalForRequest == 30)
		#expect(configuration.timeoutIntervalForResource == 60)
	}
}
