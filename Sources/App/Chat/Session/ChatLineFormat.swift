// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** The tokens and templates a printed line is spelled with.

 `defaultCommand` and the two nickname decorations are read by the printing
 path; the `logger…` templates are read by the transcript log. They are
 gathered here rather than on ``ChatLine`` because the stored line is a value
 and none of these are part of what is stored. */
nonisolated enum ChatLineFormat {
	static let actionNickname = "%@ "
	/// The command a line Glasstual printed itself carries, in place of the
	/// server command a line off the wire has.
	static let defaultCommand = "-100"
	static let loggerActionNickname = "\u{2022} %n:"
	static let loggerClock = "[%Y-%m-%dT%H:%M:%S%z]"
	static let loggerNoticeNickname = "-%n-"
	static let loggerUndefinedNickname = "<%@%n>"
	static let noticeNickname = "-%@-"
	static let specialNoticeMessage = "[%@]: %@"

	/// The sender of a message only some of the channel's members received,
	/// with the `@#channel` target it went to.
	static func statusMessageSender(_ formattedNickname: String, target: String) -> String {
		String(localized: .IRC.statusMessageSender(formattedNickname, target))
	}

	/// The sender of a private message drawn in the channel it belongs to.
	static func privateSender(_ formattedNickname: String) -> String {
		String(localized: .IRC.privateSenderInChannel(formattedNickname))
	}

	/// Our own private message to `peer`, drawn in the channel it belongs to.
	static func privateSender(_ formattedNickname: String, to peer: String) -> String {
		String(localized: .IRC.privateSenderToPeer(formattedNickname, peer))
	}

	/// The sender of a private message drawn in the query, with the channel
	/// it belongs to.
	static func channelContextSender(_ formattedNickname: String, channel: String) -> String {
		String(localized: .IRC.privateSenderChannelContext(formattedNickname, channel))
	}
}
