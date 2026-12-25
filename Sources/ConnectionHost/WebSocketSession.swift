// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

/** The WebSocket layer of one connection, from its upgrade on.

 It runs over the same TCP or TLS connection a stream does, so the TLS
 validator, legacy-suite retry, client identity, proxy and deadlines below it
 are the stream's, unchanged. Network.framework's own WebSocket protocol is
 not used: it discards every message still buffered when a close frame
 arrives, which would lose the lines a server sends just before it closes,
 and it reports a refused upgrade as a stalled connection with no status. */
struct WebSocketSession {
	var decoder: WebSocketFrameDecoder
	let lines: WebSocketLineCodec

	/** A negotiated message is one line, so the line ceiling is the message
	 ceiling. Without a subprotocol a message may batch lines, each still held
	 to the ceiling, so the message is held to one read instead. */
	init(subprotocol: WebSocketSubprotocol?) {
		let framing: WebSocketLineFraming = switch subprotocol {
		case .text: .negotiated(.text)
		case .binary: .negotiated(.binary)
		case nil: .unnegotiated
		}

		decoder = WebSocketFrameDecoder(
			maximumMessageSize: subprotocol == nil
				? ConnectionSocket.maximumDataLength
				: ConnectionSocket.maximumBufferedLineLength
		)
		lines = WebSocketLineCodec(framing: framing, maximumLineLength: ConnectionSocket.maximumBufferedLineLength)
	}
}

/// Why the server's side of a WebSocket ended before the connection did.
enum WebSocketEnding {
	case closedByPeer(code: UInt16?, reason: Data)
	case protocolViolation
	case invalidPayloadData
	case messageTooBig
}
