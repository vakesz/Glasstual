// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual

/// What a presentation double answers when its test does not care: it draws
/// nothing and keeps no history beyond the last line it printed.
extension ChatItemPresenting {
	func noteRedaction(ofMessageIdentifier _: String) {}

	func noteReaction(_: ReactionUpdate, toMessageIdentifier _: String) {}

	func noteReactorRenamed(_: ReactionUpdate) {}

	func archiveRecoveredChatLines(_: [ChatLine]) {}

	func changeScrollbackLimit() {}

	func noteMissingServerHistory(_: MissingServerHistoryState) {}

	func revealMessage(withIdentifier _: String) -> Bool {
		false
	}

	func replacePendingLine(_: ChatLine, reason _: String?) {}

	func lastRenderedLineDate() -> Date? {
		lastPrintedLine()?.readMarkerTimestamp
	}

	func newestConversationLineDate() -> Date? {
		guard let chatLine = lastPrintedLine(), chatLine.lineType.isConversation else { return nil }

		return chatLine.receivedAt
	}

	func newestMessageIdentifier(sentBy isSender: (String) -> Bool) -> String? {
		guard let chatLine = lastPrintedLine(), chatLine.lineType.isRedactableMessage,
		      let nickname = chatLine.nickname, isSender(nickname),
		      let identifier = chatLine.messageIdentifier, identifier.isEmpty == false
		else { return nil }

		return identifier
	}

	func conversationLineCount(after date: Date) -> Int {
		newestConversationLineDate().map { $0 > date } == true ? 1 : 0
	}
}

extension SessionWindowPresenting {
	/// A presenter with no access-list window has nothing to take a refusal.
	func maskListChangeRefused(
		for _: ServerSession,
		inChannelNamed _: String,
		numeric _: UInt,
		text _: String
	) -> Bool {
		false
	}
}
