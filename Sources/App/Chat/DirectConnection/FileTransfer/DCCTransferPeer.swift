// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The person a request came from: a nickname, and the network it is one on.
/// Neither identifies anyone without the other.
struct DCCTransferPeer {
	let sessionID: String
	let nickname: String
	/// How the network compares nicknames.
	let caseMapping: ISupportCaseMapping

	init(nickname: String, on host: any DirectConnectionHost) {
		sessionID = host.uniqueIdentifier
		self.nickname = nickname
		caseMapping = host.supportInfo.caseMapping
	}

	func isNamed(_ other: String) -> Bool {
		IRCCaseFolding.fold(nickname, using: caseMapping) == IRCCaseFolding.fold(other, using: caseMapping)
	}
}

/// A file as a request names it: whose it is, and what it is called on the wire.
struct DCCOfferKey {
	let peer: DCCTransferPeer
	let filename: String
}

/// Which transfer a `RESUME` or `ACCEPT` says it is about: a reverse one by its
/// token, a plain one by its port.
struct DCCResumeRequest {
	let file: DCCOfferKey
	let port: UInt16
	let token: String?
}

/// Where a peer can be reached. A reverse sender has no port: it dials.
struct DCCPeerEndpoint: Equatable {
	let address: String
	let port: UInt16
}
