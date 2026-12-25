// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// A channel's access list, and the server's answers to it.
@MainActor
protocol ChannelMaskListFixture {}

extension ChannelMaskListFixture {
	func entry(mask: String, author: String, created: Date?) -> ChannelMaskListEntry {
		var entry = ChannelMaskListEntry()
		entry.entryMask = mask
		entry.entryAuthor = author
		entry.entryCreationDate = created
		return entry
	}

	/// A joined channel on a server that advertises the ban list, with the local
	/// user holding `modes`.
	func makeList(
		modes: String,
		channelName: String,
		kind: ChannelMaskKind = .ban
	) throws -> (TestServerSession, ChannelMaskListSession) {
		let session = TestServerSession()
		session.userNickname = "local"
		session.markAsLoggedIn()
		session.supportInfo.processConfigurationData("CHANMODES=beI,k,l,imnpst PREFIX=(ov)@+ EXCEPTS=e")
		let channel = try #require(session.findConversationOrCreate(channelName))
		channel.activate()
		var member = Member(user: session.findUserOrCreate(session.userNickname), prefixes: session.currentUserPrefixes)
		member.modes = ChannelModeSymbolSet(letters: modes)
		channel.addMember(member)
		return try (session, #require(ChannelMaskListSession(maskKind: kind, in: channel)))
	}

	func sentModeLines(_ session: TestServerSession) -> [String] {
		session.sentLines.compactMap { $0 as? String }.filter { $0.hasPrefix("MODE ") }
	}

	/// Delivers a whole reply holding `masks`.
	func reply(_ masks: [(mask: String, author: String?)], to list: ChannelMaskListSession) {
		for entry in masks {
			list.receiveEntry(mask: entry.mask, setBy: entry.author, creationDate: nil)
		}
		list.finishReceiving()
	}
}
