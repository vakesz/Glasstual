// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// When the images a session leads to may be fetched on its route.
nonisolated extension SessionWebRoute {
	/// When a fetch on a route may start.
	enum FetchPolicy: Sendable, Hashable {
		/// As soon as the link or the icon is seen.
		case automatic
		/// Only when the reader asks for that one image.
		case onRequest
		/// Not at all.
		case never
	}

	/** When an image a line links to is fetched.

	 A reader's own SOCKS5 or HTTP proxy resolves the host name itself, so this
	 Mac can check only how the name is spelled, and a name that the proxy
	 resolves to an address on its own network passes that check. Whoever
	 posted the link chose that name, so the fetch waits for the reader to ask
	 for the image. A Tor exit refuses private addresses itself, and the system
	 route checks resolved addresses here, so both fetch on sight. A route that
	 cannot carry a fetch offers none. */
	var inlineImageFetch: FetchPolicy {
		switch self {
		case .system, .tor: .automatic
		case .proxy: .onRequest
		case .unavailable: .never
		}
	}

	/** When the icon a network advertises is fetched.

	 The address comes from the server, and nothing in the sidebar asks the
	 reader before fetching it, so a route where only the name's spelling can
	 be checked fetches no icon and the row keeps its glyph. */
	var networkIconFetch: FetchPolicy {
		switch self {
		case .system, .tor: .automatic
		case .proxy, .unavailable: .never
		}
	}

	/** Whether a fetch may follow a redirect to a host other than the one the
	 link named.

	 On a reader's own SOCKS5 or HTTP proxy the reader asked for that one host,
	 and a redirect could name one only that proxy's network resolves, which
	 this Mac cannot check. Tor and the system route hold every hop to the
	 same checks as the link. */
	var followsRedirectsToOtherHosts: Bool {
		switch self {
		case .system, .tor, .unavailable: true
		case .proxy: false
		}
	}

	/** When a profile picture someone set on the server is fetched.

	 The address comes from another user, and nothing asks the reader before
	 a member row or a transcript header shows it, so it follows the network
	 icon: a route where only the name's spelling can be checked fetches none
	 and the initial stands in. */
	var avatarFetch: FetchPolicy {
		networkIconFetch
	}
}
