// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What stands behind the certificate of an established TLS connection.

 The connection host decides this where it accepts or refuses the certificate.
 The raw values cross the XPC boundary. */
@objc nonisolated enum PeerCertificateAssurance: Int, Sendable {
	/// The system accepted the server's chain.
	case validated = 0
	/// The chain failed, and the user was shown why and chose to continue, for
	/// this connection or for an earlier one to the same server.
	case acceptedByUser = 1
	/// The connection is set not to check the chain, so nothing says this is
	/// the server it claims.
	case unverified = 2
}
