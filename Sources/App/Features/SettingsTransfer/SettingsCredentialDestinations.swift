// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** The places a session sends its credentials: every server it can connect to,
 and the proxy that carries the connection when one is configured. */
nonisolated enum SettingsCredentialDestinations {
	/// Reads what the keychain holds under one name.
	typealias ReadSecret = @Sendable (KeychainItem) -> KeychainReadResult

	/** `imported` under identifiers that send no stored secret anywhere new.

	 Secrets are filed under the identifiers of the session, server and channel
	 that own them, so a file that names a known one somewhere else would carry
	 its password there. Such a session gets identifiers of its own, derived from
	 what it connects to: importing the same file again finds the same network,
	 and one that has changed here since is held to the same check.

	 `accepted` are the sessions the same file has already brought in. Two that
	 shared an identifier would share the password typed for either. */
	static func safelyIdentified(
		_ imported: ServerConfig, among current: [ServerConfig], alongside accepted: [ServerConfig],
		readSecret: ReadSecret
	) throws -> ServerConfig {
		let claimed = Set(accepted.flatMap(secretItems))
		var session = imported
		while try claimed.isDisjoint(with: secretItems(of: session)) == false
			|| carriesSecretsElsewhere(session, among: current, readSecret: readSecret)
		{
			session = session.reidentified(derivedFrom: fingerprint(of: session))
		}
		return session
	}

	/// Every name a secret of `session` can be filed under.
	private static func secretItems(of session: ServerConfig) -> [KeychainItem] {
		session.keychainItems + session.dccIdentityKeychainItems
	}

	private static func carriesSecretsElsewhere(
		_ session: ServerConfig, among current: [ServerConfig], readSecret: ReadSecret
	) throws -> Bool {
		// Dropping or reordering servers sends nothing anywhere new.
		if let known = current.first(where: { $0.uniqueIdentifier == session.uniqueIdentifier }) {
			guard keys(of: session).isSubset(of: keys(of: known)) else { return true }
		} else if try isStored(
			session.sessionKeychainItems + session.dccIdentityKeychainItems, readSecret: readSecret
		) {
			return true
		}
		for server in session.serverList {
			let owners = current.filter { $0.serverList.contains { $0.uniqueIdentifier == server.uniqueIdentifier } }
			let isItsOwn = owners.contains { owner in
				owner.uniqueIdentifier == session.uniqueIdentifier && owner.serverList.contains {
					$0.uniqueIdentifier == server.uniqueIdentifier && key(of: $0) == key(of: server)
				}
			}
			if isItsOwn {
				continue
			}
			if try owners.isEmpty == false || isStored([server.keychainItem], readSecret: readSecret) {
				return true
			}
		}
		for conversation in session.conversationList {
			let owners = current.filter {
				$0.conversationList.contains { $0.uniqueIdentifier == conversation.uniqueIdentifier }
			}
			if owners.contains(where: { $0.uniqueIdentifier == session.uniqueIdentifier }) {
				continue
			}
			if try owners.isEmpty == false || isStored([conversation.keychainItem], readSecret: readSecret) {
				return true
			}
		}
		return false
	}

	/// Whether the keychain still holds a secret nothing on this Mac names. A
	/// network an import replaced leaves its own behind.
	private static func isStored(_ items: [KeychainItem], readSecret: ReadSecret) throws -> Bool {
		try items.contains { item in
			switch readSecret(item) {
			case .absent: return false
			case .present: return true
			case let .unreadable(status):
				if let error = KeychainReadError(KeychainSecrets(failures: [item: status])) {
					throw error
				}
				return true
			}
		}
	}

	/// What `imported` reaches that `existing` does not: its servers in file
	/// order, then its proxy.
	static func added(by imported: ServerConfig, to existing: ServerConfig) -> [SettingsRiskyChange.Destination] {
		let known = keys(of: existing)
		var destinations: [SettingsRiskyChange.Destination] = []
		for server in imported.serverList where known.contains(key(of: server)) == false {
			let destination = SettingsRiskyChange.Destination.server(endpoint(of: server))
			if destinations.contains(destination) == false {
				destinations.append(destination)
			}
		}
		if let key = proxyKey(of: imported), known.contains(key) == false, let host = imported.proxyAddress {
			destinations.append(.proxy(host: host, port: imported.proxyPort))
		}
		return destinations
	}

	/// Which identifier goes with which address, so a file that trades two
	/// servers' identifiers makes another network.
	private static func fingerprint(of session: ServerConfig) -> String {
		let servers = session.serverList.map { "\($0.uniqueIdentifier)@\(key(of: $0))" }.sorted()
		return (servers + [proxyKey(of: session)].compactMap(\.self)).joined(separator: "|")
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
	private static func key(of server: ServerEndpoint) -> String {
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
