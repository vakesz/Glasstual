// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Channel mask kinds")
struct ChannelMaskKindTests {
	@Test("A list's entries and its end name the same list", arguments: [
		(ServerNumeric.banlist, ServerNumeric.endofbanlist, ChannelMaskKind.ban),
		(.exceptlist, .endofexceptlist, .banException),
		(.invitelist, .endofinvitelist, .inviteException),
		(.quietlist, .endofquietlist, .quiet),
	])
	func numericsNameTheirList(_ entry: ServerNumeric, _ end: ServerNumeric, _ kind: ChannelMaskKind) {
		#expect(ChannelMaskKind(numeric: entry) == kind)
		#expect(ChannelMaskKind(numeric: end) == kind)
	}

	@Test("A numeric that belongs to no list names none")
	func otherNumericsNameNoList() {
		#expect(ChannelMaskKind(numeric: .channelmodeis) == nil)
	}
}
