// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Whether history can be asked for, and what the session already has.
extension ServerSession {
	func chatHistoryRequestLimit() -> UInt {
		ChatHistoryLimit.clamp(ChatHistoryPolicy.defaultRequestLimit, serverMaximum: supportInfo.chatHistoryMaximumLines)
	}

	/// The references the server takes: `MSGREFTYPES`, less message
	/// identifiers once it has refused one on this connection.
	var chatHistoryReferenceSupport: ChatHistoryReferenceSupport {
		var support = supportInfo.chatHistoryReferences
		if chatHistory.refusesMessageIdentifiers {
			support.messageIdentifiers = false
		}
		return support
	}

	func chatHistoryIsAvailable(for conversation: Conversation) -> Bool {
		let target = supportInfo.casefoldString(conversation.name)
		return ChatHistoryPolicy.canUseServerHistory(
			isLoggedIn: isLoggedIn,
			capabilityEnabled: environment.settings.requestChatHistory
				&& isCapabilityEnabled(.chatHistory),
			isConsole: conversation.isConsole,
			isDirectChat: conversation.isDirectChat,
			isZNCDirectConversation: conversation.isDirect && conversation.isDirectForZNCUser,
			targetFailed: chatHistory.failedTargets.contains(target)
		)
	}

	func chatHistoryTimestamp(for date: Date) -> String {
		"timestamp=\(DateFormatting.iso8601String(from: date))"
	}

	func newestKnownServerTimestamp(for conversation: Conversation) -> Date? {
		let viewDate = conversation.lastLine?.serverTimestamp
		let storeDate = Scrollback.shared.duplicates.newestReadMarkerTimestamp(forView: conversation.uniqueIdentifier)
		return [viewDate, storeDate].compactMap(\.self).max()
	}

	/** The newest line a person wrote in `conversation`, on screen or in storage.

	 A read marker is answered against this rather than the most recent local event:
	 joining prints a join line, a topic and a mode stamped now, and a marker
	 older than that burst does not mean anything in it went unread. */
	func newestKnownConversationLineDate(for conversation: Conversation) -> Date? {
		let viewDate = conversation.presentation?.newestConversationLineDate()
		let storeDate = Scrollback.shared.duplicates
			.newestConversationLineDate(forView: conversation.uniqueIdentifier)
		return [viewDate, storeDate].compactMap(\.self).max()
	}

	func noteConversationActivated(_ conversation: Conversation) {
		guard !isTerminating else { return }
		requestChatHistory(for: conversation)
		requestReadMarker(for: conversation)
	}
}
