// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

/// One received message, as the user's message rules read it.
struct MessageRuleSubject {
	enum Kind: Equatable {
		/// A command or a numeric, by its name on the wire.
		case command(String)
		/// Text somebody wrote.
		case line(ChatLineKind)
	}

	/// What the author was to the channel when the message arrived. A PART or a
	/// QUIT has taken them off the member list by the time its rules are read.
	struct Membership: Equatable {
		let ranks: UserRank
		/// When they joined, in seconds since 1970.
		let creationTime: TimeInterval
	}

	let kind: Kind
	let text: String?
	let author: Prefix
	/// Whether the author is the local user, under the server's casemapping.
	let authorIsMyself: Bool
	let authorMembership: Membership?
	let destination: Conversation?
	let parameters: [String]
}

extension MessageRuleSubject.Membership {
	init(_ member: Member) {
		self.init(ranks: member.ranks, creationTime: member.creationTime)
	}
}
