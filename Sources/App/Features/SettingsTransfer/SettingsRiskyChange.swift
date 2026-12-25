// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** A change an imported file makes that can run a command or widen what
 Glasstual trusts, which the preview spells out rather than counts. */
nonisolated enum SettingsRiskyChange: Hashable, Sendable {
	/// A rule the file adds or changes whose action sends commands.
	case messageRuleAction(title: String, action: String)
	/// A rule that would start hiding messages, or hide different ones.
	case messageRuleHides(title: String)
	/// A rule that would send copies of messages somewhere new.
	case messageRuleForwards(title: String, destination: String)
	/// Link schemes the transcript would start treating as links.
	case linkSchemes([String])
	/// A setting that would take the value its declaration warns about.
	case setting(name: String)
	/// What CTCP VERSION requests would be answered with.
	case ctcpVersionReply(String)
	/// Commands a server would send each time it connects.
	case connectCommands(server: String, commands: [String])
	/// A server the file points somewhere other than where this Mac's copy goes.
	case serverEndpoint(server: String, from: Endpoint, to: Endpoint, outcome: EndpointOutcome)
	/// A server that connects without checking the certificate chain it is shown.
	case certificateValidationDisabled(server: String)
	/// A place the file would send a known server's credentials that this Mac's copy never does.
	case newDestination(server: String, destination: Destination, mode: SettingsTransferMode)
	/// A server that would no longer connect through Tor or the proxy this Mac's copy uses.
	case routeAbandoned(server: String, route: Route)

	/// What carries a connection in place of this Mac's own address.
	enum Route: Hashable, Sendable {
		case tor
		case proxy(host: String, port: UInt16)
	}

	/// Somewhere credentials would go: another server, or the proxy that carries the connection.
	enum Destination: Hashable, Sendable {
		case server(Endpoint)
		case proxy(host: String, port: UInt16)
	}

	/// Where a server connects, as the preview names it.
	struct Endpoint: Hashable, Sendable {
		let host: String
		let port: UInt16
		let isEncrypted: Bool
		/// The `ws://` or `wss://` URL for a WebSocket server, nil for IRC.
		var webSocketURL: String?
	}

	/// What the import does with the server whose endpoint moved.
	enum EndpointOutcome: Hashable, Sendable {
		/// The server is updated in place and keeps its saved passwords.
		case sameServer
		/// The file's server is added beside this Mac's, which keeps its secrets and history.
		case newServerExistingKept
		/// The file's server replaces this Mac's, whose secrets and history stay behind.
		case newServerExistingRemoved
	}
}
