// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Why a DCC transfer or direct chat could not start, or stopped early.
nonisolated enum DCCTransferError: Error, Equatable, Sendable {
	case connectTimeout
	/// The connection stopped moving data: a write did not complete in time,
	/// or a download went too long without receiving anything.
	case stalled
	case closedByPeer
	case noOpenPort
	case badParameter
	/// The network interface the user chose to dial from has no usable address.
	case interfaceUnavailable(String)
	/// The only connection to reach the listening port came from somewhere
	/// other than the peer the transfer was negotiated with.
	case rejectedPeerAddress
	/// The peer pushed more bytes than the transfer announced.
	case oversizedTransfer
	case fileUnreadable
	case fileUnwritable
	case storageFull
	case network(String)
	/// The decision about a secure peer's certificate went against it, or was
	/// not made in time.
	case peerCertificateRejected
	/// A secure peer presented no certificate and one is required.
	case peerCertificateRequired
	/// A secure peer's certificate has a key below the accepted strength.
	case weakPeerCertificate
	/// TLS could not agree with the peer, with the reason Security gave.
	case tlsHandshakeFailed(String)
	/// This side's own certificate could not be loaded or created, so a secure
	/// connection was not attempted.
	case identityUnavailable

	/// How a failure reaches the feature driving a DCC connection: one of the
	/// cases above passes through, and anything else the network raised is
	/// reported with the text it came with.
	init(mapping error: Error) {
		self = error as? DCCTransferError ?? .network(error.localizedDescription)
	}
}
