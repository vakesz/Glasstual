// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/** Where the next connection goes, when it is not the next configured server.

 `secured` is decided by whoever asks for the endpoint, from the connection it
 replaces. A redirect or a `/conn` that dropped to plaintext would send the
 account password the encrypted connection was protecting in clear, so neither
 may ask for less encryption than the session it follows had. */
struct PendingIRCEndpoint {
	enum Reason {
		case stsUpgrade
		case serverRedirect
		case userCommand
	}

	let host: String
	let port: UInt16
	let secured: Bool
	let origin: ServerEndpoint?
	let reason: Reason
	/// How the endpoint is reached. An STS upgrade is always IRC over TLS: the
	/// policy names a TLS port, and that is the only one the server vouched for.
	var transport: ServerTransport = .irc
	var webSocketPath = "/"

	var credentialEndpoint: ServerEndpoint? {
		// Only STS carries endpoint credentials across a reconnect. Redirects
		// and explicit /conn targets do not inherit another endpoint's PASS.
		guard reason == .stsUpgrade,
		      let origin, origin.serverAddress.caseInsensitiveCompare(host) == .orderedSame else { return nil }
		return origin
	}

	/** The configured server entry this endpoint's credentials may come from.

	 An STS upgrade keeps the entry it upgraded. A redirect or `/conn` that
	 lands on a host the network's own server list names is that entry: the
	 user configured the host, so its password goes to it. Any other host is
	 somebody the user never configured, and a redirect is server-controlled
	 input, so nothing is sent there. Of several entries for one host, the one
	 with this port comes first. */
	func credentialEndpoint(among servers: [ServerEndpoint]) -> ServerEndpoint? {
		if let inherited = credentialEndpoint {
			return inherited
		}

		let entries = servers.filter { $0.serverAddress.caseInsensitiveCompare(host) == .orderedSame }
		return entries.first { $0.serverPort == port } ?? entries.first
	}
}
