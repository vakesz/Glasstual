// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// Which server the next connect dials, and which one the current connection dialled.
struct EndpointSelection {
	/// Where the next connect goes, when it is not the next configured server.
	var pending: PendingIRCEndpoint?
	/// The configured server this connection selected, while it lasts. `nil`
	/// for an explicit endpoint that is none of them.
	var current: ServerEndpoint?
	/// The index in `config.serverList` the last connect attempt dialled, or
	/// `nil` when none has been dialled yet. It survives teardown, so the next
	/// attempt moves on to the next server.
	var lastIndex: UInt?
	/// Whether the current connection attempt already followed a server
	/// redirect. A second one is not followed, so two servers that name each
	/// other cannot pass the session back and forth. An STS upgrade belongs to
	/// the same attempt and keeps the answer.
	private(set) var followedRedirect = false

	/// What one connect dials.
	struct Target: Equatable {
		let host: String
		let port: UInt16
		let secured: Bool
		let reason: PendingIRCEndpoint.Reason?
		var transport: ServerTransport = .irc
		var webSocketPath = "/"
	}

	/** Takes the pending endpoint, or advances the rotation over `servers`.

	 A pending endpoint whose host is a valid address is dialled as it is. Any
	 other connect takes the server `retrying` names, or the one after the last
	 dialled, wrapping at the end. `servers` must not be empty. */
	mutating func take(from servers: [ServerEndpoint], retrying identifier: String?) -> Target {
		precondition(servers.isEmpty == false)
		let endpoint = pending
		pending = nil
		switch endpoint?.reason {
		case .serverRedirect: followedRedirect = true
		case .stsUpgrade: break
		case .userCommand, nil: followedRedirect = false
		}
		current = endpoint?.credentialEndpoint(among: servers)
		if let endpoint, endpoint.host.isValidInternetAddress {
			return Target(
				host: endpoint.host,
				port: endpoint.port,
				secured: endpoint.secured,
				reason: endpoint.reason,
				transport: endpoint.transport,
				webSocketPath: endpoint.webSocketPath
			)
		}

		let retryIndex = servers.firstIndex { $0.uniqueIdentifier == identifier }
		let nextIndex = retryIndex.map(UInt.init)
			?? lastIndex.map { ($0 + 1) % UInt(servers.count) } ?? 0
		lastIndex = nextIndex
		let selected = servers[Int(nextIndex)]
		current = selected
		return Target(
			host: selected.serverAddress,
			port: selected.serverPort,
			secured: selected.prefersSecuredConnection,
			reason: endpoint?.reason,
			transport: selected.transport,
			webSocketPath: selected.webSocketPath
		)
	}

	/// Forgets a redirect that is still waiting for its reconnect delay, so
	/// that a cancelled one is not what the next Connect dials.
	mutating func dropPendingRedirect() {
		if pending?.reason == .serverRedirect {
			pending = nil
		}
	}
}
