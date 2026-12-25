// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import Network

/** How a web request made on behalf of one session reaches the network.

 A session configured for a SOCKS, HTTP or Tor proxy hides the reader's address
 from its IRC network, and an image a line links to, the icon the network
 advertises or a file sent to its file host must not undo that. The route
 follows the session's configuration, not its live connection: a request goes
 through the configured proxy even while disconnected, or after the user
 connected once without it. A configured proxy is never bypassed; a request it
 cannot carry fails. */
nonisolated enum SessionWebRoute: Sendable, Hashable {
	/// The system's own proxy settings, which URLSession applies by itself.
	case system
	/// The local Tor listener a Tor session connects through.
	case tor
	/// The SOCKS5 or HTTP proxy the reader configured for the session.
	case proxy(Proxy)
	/// A proxy is configured but has no address, so nothing may be requested.
	case unavailable

	/// The proxy of a route has no address, or the Tor it names is not running.
	struct ProxyUnavailable: Error, Equatable {}

	enum ProxyKind: Sendable, Hashable {
		case socks5
		case httpConnect
	}

	struct Proxy: Sendable, Hashable {
		var kind: ProxyKind
		var host: String
		var port: UInt16
		var username: String?
		var password: String?

		/// The Network proxy a URLSession must use, with no failover to a
		/// direct connection.
		var configuration: ProxyConfiguration {
			let endpoint = NWEndpoint.hostPort(
				host: NWEndpoint.Host(host),
				port: NWEndpoint.Port(integerLiteral: port)
			)

			var configuration = switch kind {
			case .socks5: ProxyConfiguration(socksv5Proxy: endpoint)
			case .httpConnect: ProxyConfiguration(httpCONNECTProxy: endpoint)
			}

			configuration.allowFailover = false

			if let username, let password {
				configuration.applyCredential(username: username, password: password)
			}

			return configuration
		}
	}

	/// The route of a session whose proxy setting is `proxyKind`. The other
	/// values matter only to a proxy that has them.
	init(proxyKind: ConnectionProxyKind, address: String?, port: UInt16, username: String?, password: String?) {
		let kind: ProxyKind
		switch proxyKind {
		case .none, .automatic:
			self = .system
			return
		case .tor:
			// Tor separates circuits by credential; the connection host sends none either.
			self = .tor
			return
		case .socks5:
			kind = .socks5
		case .HTTP:
			kind = .httpConnect
		}

		guard let address, address.isEmpty == false else {
			self = .unavailable
			return
		}

		var proxy = Proxy(kind: kind, host: address, port: port)

		if let username, username.isEmpty == false, let password, password.isEmpty == false {
			proxy.username = username
			proxy.password = password
		}

		self = .proxy(proxy)
	}

	/// Whether a host name may be looked up on this Mac. Through a proxy it may
	/// not: the lookup itself would tell the resolver what is being fetched.
	var resolvesNamesLocally: Bool {
		switch self {
		case .system, .unavailable: true
		case .tor, .proxy: false
		}
	}

	/** The proxy a request on this route goes through, or nil on the system route.

	 Tor Browser and a Tor service of its own listen on different ports, so
	 `torPort` is asked when the request starts, as the connection host asks
	 before it dials. A route whose proxy has no address, or a Tor that is not
	 running, throws: a request never goes around the proxy. */
	func proxy(
		torPort: @Sendable () async -> UInt16? = TorListener.acceptingPort
	) async throws(ProxyUnavailable) -> Proxy? {
		switch self {
		case .system:
			return nil
		case let .proxy(proxy):
			return proxy
		case .tor:
			guard let port = await torPort() else { throw ProxyUnavailable() }
			return Proxy(kind: .socks5, host: TorListener.address, port: port)
		case .unavailable:
			throw ProxyUnavailable()
		}
	}

	/// An ephemeral session that keeps no cache, cookie or credential, routed
	/// through `proxy`, if any, with no failover to a direct connection.
	static func privateConfiguration(
		through proxy: Proxy?,
		idleTimeout: TimeInterval,
		totalTimeout: TimeInterval,
		protocolClasses: [URLProtocol.Type] = []
	) -> URLSessionConfiguration {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.urlCache = nil
		configuration.httpCookieStorage = nil
		configuration.urlCredentialStorage = nil
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		configuration.timeoutIntervalForRequest = idleTimeout
		configuration.timeoutIntervalForResource = totalTimeout
		if let proxy {
			configuration.proxyConfigurations = [proxy.configuration]
		}
		if protocolClasses.isEmpty == false {
			configuration.protocolClasses = protocolClasses
		}
		return configuration
	}
}
