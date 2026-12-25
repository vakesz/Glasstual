// Copyright (c) 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Security

/// Everything the transport reports, in the order it happened.
///
/// The socket publishes the results of its async Network.framework operations
/// here, and the host reads them from one `AsyncStream` in wire order. The last
/// event is always `disconnected`, whatever became of the connection.
enum SocketEvent: Sendable {
	case willConnectToProxy(host: String, port: UInt16)
	case connected(host: String?)
	/// TLS is up.
	case secured(NegotiatedSecurity)
	/// The WebSocket upgrade finished, with the subprotocol the server chose.
	case negotiatedSubprotocol(String?)
	/// The complete lines of one read. The transport reads no further until
	/// `acknowledged` finishes, which the host hands to the application's reply.
	case received([Data], acknowledged: AsyncStream<Void>.Continuation)
	case willSend(Data)
	case didSend
	case closedReadStream
	case disconnected(ConnectionError?)
}

/// What a finished TLS handshake settled on.
struct NegotiatedSecurity: Sendable {
	let protocolVersion: tls_protocol_version_t
	let cipherSuite: tls_ciphersuite_t
	/// The DER of the server's certificate.
	let leafCertificate: Data?
	let assurance: PeerCertificateAssurance
}
