// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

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

/** Who made an offer, beyond the nickname they used for it.

 A nickname can be taken by somebody else once its owner leaves, so it does not
 say that two offers come from one person. */
nonisolated struct DCCPeerIdentity: Equatable, Sendable {
	/// The services account the server reported for them.
	let account: String?
	/// Their `user@host`.
	let userHost: String?

	/// Nothing the server vouched for. It is the same person as nobody.
	static let unknown = DCCPeerIdentity(account: nil, hostmask: nil)

	init(account: String?, hostmask: String?) {
		self.account = account.flatMap { $0.isEmpty || $0 == "*" ? nil : $0 }
		userHost = hostmask.flatMap { mask in
			mask.firstIndex(of: "!").map { String(mask[mask.index(after: $0)...]) }
		}
	}

	/** Whether both are one person: the account decides where both have one,
	 and `user@host` where either has none. */
	func isSamePerson(as other: DCCPeerIdentity, caseMapping: ISupportCaseMapping) -> Bool {
		func matches(_ first: String, _ second: String) -> Bool {
			IRCCaseFolding.fold(first, using: caseMapping) == IRCCaseFolding.fold(second, using: caseMapping)
		}
		if let account, let otherAccount = other.account {
			return matches(account, otherAccount)
		}
		guard let userHost, let otherUserHost = other.userHost else { return false }
		return matches(userHost, otherUserHost)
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
