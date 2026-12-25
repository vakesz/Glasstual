// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The places a session sends its credentials: every server it can connect to,
 and the proxy that carries the connection when one is configured. */
nonisolated enum SettingsCredentialDestinations {
	/// What `imported` reaches that `existing` does not: its servers in file
	/// order, then its proxy.
	static func added(
		by imported: ServerConfig, to existing: ServerConfig
	) -> [(key: String, destination: SettingsRiskyChange.Destination)] {
		var known = keys(of: existing)
		var destinations: [(key: String, destination: SettingsRiskyChange.Destination)] = []
		for server in imported.serverList where known.insert(serverKey(server)).inserted {
			destinations.append((serverKey(server), .server(endpoint(of: server))))
		}
		if let key = proxyKey(of: imported), known.insert(key).inserted, let host = imported.proxyAddress {
			destinations.append((key, .proxy(host: host, port: imported.proxyPort)))
		}
		return destinations
	}

	/// Whether `imported` reaches a destination `existing` does not. Dropping or
	/// reordering servers sends nothing anywhere new.
	static func areWidened(from existing: ServerConfig, to imported: ServerConfig) -> Bool {
		keys(of: imported).isSubset(of: keys(of: existing)) == false
	}

	static func fingerprint(of session: ServerConfig) -> String {
		keys(of: session).sorted().joined(separator: "|")
	}

	/// Where the session connects first, as the preview names it.
	static func firstEndpoint(of session: ServerConfig) -> SettingsRiskyChange.Endpoint? {
		session.serverList.first.map(endpoint)
	}

	private static func endpoint(of server: ServerEndpoint) -> SettingsRiskyChange.Endpoint {
		.init(
			host: server.serverAddress,
			port: server.serverPort,
			isEncrypted: server.prefersSecuredConnection,
			webSocketURL: server.webSocketURL
		)
	}

	private static func keys(of session: ServerConfig) -> Set<String> {
		var destinations = Set(session.serverList.map(serverKey))
		if let proxy = proxyKey(of: session) {
			destinations.insert(proxy)
		}
		return destinations
	}

	private static func serverKey(_ server: ServerEndpoint) -> String {
		if let url = server.webSocketURL {
			return url.lowercased()
		}
		return "\(server.serverAddress.lowercased()):\(server.serverPort)"
	}

	private static func proxyKey(of session: ServerConfig) -> String? {
		guard session.proxyType == .socks5 || session.proxyType == .HTTP, let address = session.proxyAddress else {
			return nil
		}
		return "proxy-\(session.proxyType.rawValue):\(address.lowercased()):\(session.proxyPort)"
	}
}
