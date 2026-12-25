// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** A count interpolated into a fixed English plural reads "1 characters", and
 no translation can agree with its own grammar either. */
@MainActor
@Suite("Counted strings")
struct StringCatalogTests {
	@Test(
		"A counted string reads its singular and its plural",
		arguments: [
			(
				String(localized: .IRC.delayingAutoConnectForSeconds(arg1: UInt(1))),
				"Delaying auto connect for 1 second"
			),
			(
				String(localized: .IRC.delayingAutoConnectForSeconds(arg1: UInt(30))),
				"Delaying auto connect for 30 seconds"
			),
			(String(localized: .IRC.netsplitAndNetjoinSummariesMore("alice", arg2: UInt(1))), "alice, … and 1 more"),
			(String(localized: .ServerChannelList.publicChannelCount(1)), "1 public channel"),
			(String(localized: .ServerChannelList.publicChannelCount(42)), "42 public channels"),
			(String(localized: .ChannelSpotlight.unreadMessageCount(1)), "1 unread message"),
			(String(localized: .ChannelSpotlight.unreadMessageCount(2)), "2 unread messages"),
			(String(localized: .ChannelSpotlight.highlightCount(1)), "1 highlight"),
			(String(localized: .ChannelSpotlight.highlightCount(2)), "2 highlights"),
			(CommonValidationStrings.maximumLength(1), "Maximum length is 1 byte."),
		]
	)
	func countedStringsReadInFull(text: String, expected: String) {
		#expect(text == expected)
	}

	/// The part around the count; each one is closed by the text that follows
	/// the noun, so a plural cannot pass for a singular.
	@Test(
		"A counted console line agrees with its count",
		arguments: [
			(String(localized: .IRC.youHaveExceededTheMaximumTopic("Libera.Chat", arg2: 1)), "which is 1 character."),
			(String(localized: .IRC.youHaveExceededTheMaximumKick("Libera.Chat", arg2: 1)), "which is 1 character."),
			(String(localized: .IRC.youHaveExceededTheMaximumAway("Libera.Chat", arg2: 300)), "which is 300 characters."),
			(String(localized: .IRC.joinRefusedNameTooLong("#swift", arg2: 1)), "channel names of at most 1 character."),
			(String(localized: .IRC.joiningWouldExceedTheLimit("#swift", arg2: UInt(1), "#")), "the limit of 1 channel with"),
			(String(localized: .IRC.presenceListIsFull(2, arg2: 1)), "keeps at most 1 presence entry."),
			(
				String(localized: .IRC.netsplitBetweenAndUsersLeft("irc.hub", "irc.leaf", arg3: UInt(1), "alice")),
				": 1 user left ("
			),
			(
				String(localized: .IRC.netjoinBetweenAndUsersRejoined("irc.hub", "irc.leaf", arg3: UInt(1), "alice")),
				": 1 user rejoined ("
			),
			(String(localized: .ServerChannelList.listTruncatedNotice(1)), "the largest one is here"),
			(String(localized: .ServerChannelList.listTruncatedNotice(20)), "the 20 largest are here"),
		]
	)
	func countedLinesAgreeWithTheirCount(line: String, expected: String) {
		#expect(line.contains(expected))
	}
}
