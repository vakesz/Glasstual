// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** What a stored line reads as in plain text.

 The transcript log is what this exists for: a line written to disk carries its
 own clock and nickname decoration because nothing replays a theme over it
 later. It sits beside the logger rather than on ``ChatLine`` so that the stored
 value stays a value, without a conversation or the main actor. */
@MainActor
extension ChatLine {
	var renderedBodyForTranscriptLog: String {
		renderedBodyForTranscriptLog(in: nil)
	}

	func renderedBodyForTranscriptLog(in conversation: Conversation?) -> String {
		/* The transcript log writes its own clock, not the theme's: a line on
		 disk is read without one. */
		var components = [DateFormatting.timestamp(receivedAt, format: ChatLineFormat.loggerClock) ?? ""]

		let nicknameFormat = switch lineType {
		case .action: ChatLineFormat.loggerActionNickname
		case .notice: ChatLineFormat.loggerNoticeNickname
		default: ChatLineFormat.loggerUndefinedNickname
		}

		if let formattedNickname = formattedNickname(in: conversation, with: nicknameFormat) {
			let privateContext = ChatLinePrivateContext(
				channelContext: channelContext,
				privatePeer: privatePeer,
				conversationName: conversation?.name ?? "",
				caseMapping: conversation?.associatedSession?.supportInfo.caseMapping ?? .rfc1459
			)
			if let privateContext {
				components.append(privateContext.sender(formattedNickname))
			} else {
				components.append(statusMessageTarget.map {
					ChatLineFormat.statusMessageSender(formattedNickname, target: $0)
				} ?? formattedNickname)
			}
		}

		components.append(messageBody)

		return (components.joined(separator: " ") as NSString).stripIRCEffects
	}
}
