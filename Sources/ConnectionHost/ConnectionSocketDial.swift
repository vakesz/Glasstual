// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

extension ConnectionSocket {
	/** Everything that belongs to one dial.

	 A connection makes at most two: the second offers the suites without
	 forward secrecy. It starts from a new value, so nothing the first one
	 learned about its peer can pass for something the second one saw. */
	struct Dial {
		/// State callbacks and deadlines can finish after a failed dial has
		/// already given way to the next. Only the current dial may act on them.
		let generation: Int

		/// Whether this dial offers the suites with no forward secrecy, so that
		/// they are offered once and once only.
		let offersLegacyCipherSuites: Bool

		/// Where this dial goes first, when a proxy stands before the server.
		var proxy: ProxyEndpoint?

		var connection: TransportConnection?

		/// What the certificate validator learned about the peer's chain.
		var trust: ServerTrustEvaluation?

		/// Why the peer's certificate was let through, once it was.
		var assurance: PeerCertificateAssurance?

		/// Whether the negotiated TLS session has been reported.
		var isSecured = false

		/** The OSStatus of the TLS failure that ended the dial, when that is
		 what ended it.

		 Kept as the number: the legacy retry is decided from the code, and by
		 the time the failure is a `ConnectionError` it is a sentence. */
		var tlsFailureCode: Int?

		/// The first reason given for ending the dial.
		var failure: ConnectionError?

		/** Frames the reads into IRC lines.

		 The terminator is CRLF, and a server whose MOTD file has CRLF endings
		 writes `CR CR LF`, so every trailing CR goes with the terminator; a line
		 with nothing left in it is not a message. */
		var framer = LineFramer(
			maximumLineLength: ConnectionSocket.maximumBufferedLineLength,
			stripsCarriageReturns: true,
			dropsEmptyLines: true
		)

		/// The WebSocket layer above the transport, from the completed upgrade
		/// on. Nil on a stream connection.
		var webSocket: WebSocketSession?

		/// Whether the WebSocket close frame has gone out. RFC 6455 allows one
		/// per connection, whichever side starts the closing handshake.
		var webSocketCloseSent = false

		static let first = Dial(generation: 1, offersLegacyCipherSuites: false)

		/// The one extra dial, through the same proxy.
		func retryOfferingLegacyCipherSuites() -> Dial {
			Dial(generation: generation + 1, offersLegacyCipherSuites: true, proxy: proxy)
		}
	}
}
