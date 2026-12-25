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
		for server in imported.serverList where known.insert(key(of: server)).inserted {
			destinations.append((key(of: server), .server(endpoint(of: server))))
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

	/** Whether `imported` names a stored secret that belongs to something else.

	 A server's password and a channel's key are filed under identifiers of
	 their own, so a file that gives a known one to another session, or a known
	 server's to another address, would send that secret there. */
	static func claimsForeignSecrets(_ imported: ServerConfig, among current: [ServerConfig]) -> Bool {
		let claimsServer = imported.serverList.contains { server in
			let owners = current.flatMap { session in
				session.serverList.filter { $0.uniqueIdentifier == server.uniqueIdentifier }.map { (session, $0) }
			}
			return owners.isEmpty == false && owners.contains { session, owned in
				session.uniqueIdentifier == imported.uniqueIdentifier && key(of: owned) == key(of: server)
			} == false
		}
		return claimsServer || imported.conversationList.contains { conversation in
			let owners = current.filter { session in
				session.conversationList.contains { $0.uniqueIdentifier == conversation.uniqueIdentifier }
			}
			return owners.isEmpty == false
				&& owners.contains { $0.uniqueIdentifier == imported.uniqueIdentifier } == false
		}
	}

	/// The servers `imported` would reach without encryption that `existing`
	/// only reaches with it, each with the endpoint it has there.
	static func decrypted(
		by imported: ServerConfig, from existing: ServerConfig
	) -> [(server: ServerEndpoint, previous: ServerEndpoint)] {
		var seen: Set<String> = []
		return imported.serverList.compactMap { server in
			let key = key(of: server)
			let known = existing.serverList.filter { Self.key(of: $0) == key }
			guard server.prefersSecuredConnection == false, let first = known.first,
			      known.allSatisfy(\.prefersSecuredConnection), seen.insert(key).inserted
			else { return nil }
			return (server, first)
		}
	}

	/// The proxy of `existing` that `imported` would stop connecting through
	/// without naming another in its place, or Tor whenever it is given up.
	static func abandonedRoute(
		from existing: ServerConfig, to imported: ServerConfig
	) -> SettingsRiskyChange.Route? {
		if existing.proxyType == .tor {
			return imported.proxyType == .tor ? nil : .tor
		}
		guard proxyKey(of: existing) != nil, let host = existing.proxyAddress,
		      imported.proxyType != .tor, proxyKey(of: imported) == nil
		else { return nil }
		return .proxy(host: host, port: existing.proxyPort)
	}

	static func endpoint(of server: ServerEndpoint) -> SettingsRiskyChange.Endpoint {
		.init(
			host: server.serverAddress,
			port: server.serverPort,
			isEncrypted: server.prefersSecuredConnection,
			webSocketURL: server.webSocketURL
		)
	}

	private static func keys(of session: ServerConfig) -> Set<String> {
		var destinations = Set(session.serverList.map(key(of:)))
		if let proxy = proxyKey(of: session) {
			destinations.insert(proxy)
		}
		return destinations
	}

	/// The address that tells one server from another, whatever its encryption.
	static func key(of server: ServerEndpoint) -> String {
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
