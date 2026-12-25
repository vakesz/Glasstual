// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** Which framing carries IRC lines between the host and the server.

 Travels inside ``ConnectionConfigEnvelope`` only. The TLS, proxy and address
 settings beside it apply to both: a WebSocket runs over the same TCP or TLS
 connection a stream does. */
nonisolated enum ConnectionTransport: Codable, Sendable, Equatable {
	/// TCP or TLS carrying CRLF-terminated lines.
	case stream
	/// An RFC 6455 WebSocket carrying one IRC line per message, as the IRCv3
	/// WebSocket specification describes.
	case webSocket(WebSocketTransportOptions)
}
