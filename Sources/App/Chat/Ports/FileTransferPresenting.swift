// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the connections ask of the file-transfer feature.

 The feature decides where files come from and go, and shows the transfers. The
 transfers themselves, and which one a peer's request is about, are
 ``DCCFileTransferRegistry``'s. */
@MainActor
protocol FileTransferPresenting: AnyObject {
	/** Lists an inbound `DCC SEND`, and starts it when the settings say an offer
	 from a peer the user already knows downloads on its own.

	 The identifier a notification for the offer should name, or `nil` when the
	 offer was refused outright. */
	func addReceiver(
		for session: ServerSession,
		nickname: String,
		address: String,
		port: UInt16,
		filename: String,
		filesize: UInt64,
		token: String?,
		security: DCCOfferSecurity,
		origin: FileTransferOrigin,
		identity: DCCPeerIdentity,
		peerIsKnown: Bool
	) -> String?

	/// Offers `path` to `nickname`, reserving the file first. `completion`
	/// receives the transfer's identifier, or `nil` when it could not be offered.
	func offerSender(
		for session: ServerSession,
		nickname: String,
		path: String,
		autoOpen: Bool,
		accessURL: URL?,
		secure: Bool,
		completion: @escaping (String?) -> Void
	)

	/// Stops the downloads XDCC requests of this session turned into, from
	/// `bot`, for `/xdcc cancel`.
	func stopRequestedTransfers(from bot: String, on session: ServerSession)

	/// The session's XDCC requests changed; the window lists the ones waiting.
	func xdccRequestsDidChange(on session: ServerSession)
}
