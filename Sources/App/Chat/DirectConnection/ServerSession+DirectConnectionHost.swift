// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession: DirectConnectionHost, DirectChatHost, DCCQuestionHost, XDCCHost {
	var owningSession: ServerSession {
		self
	}

	var startupIdentifier: UUID {
		startup.identifier
	}

	func printDirectConnectionLine(_ text: String) {
		print(text, by: nil, in: nil, as: .dccFileTransfer, command: ChatLineFormat.defaultCommand)
	}

	func printDirectChatMessage(
		_ text: String, by nickname: String, in conversation: Conversation, as lineType: ChatLineKind
	) {
		print(text, by: nickname, in: conversation, as: lineType, command: "PRIVMSG", receivedAt: Date(), isEncrypted: false)
	}

	func notifyDirectChatMessage(
		_ text: String, from nickname: String, in conversation: Conversation, as lineType: ChatLineKind
	) {
		notifyEvent(.privateMessage, lineType: lineType, target: conversation, nickname: nickname, text: text)
	}

	func notifyFileTransfer(
		_ type: UserNotificationEvent,
		nickname: String,
		filename: String,
		filesize totalFilesize: UInt64,
		requestIdentifier identifier: String
	) {
		let description = type.fileTransferBody(filename: filename, byteCount: totalFilesize)

		notifyEvent(
			type,
			lineType: .undefined,
			target: nil,
			nickname: nickname,
			text: description,
			/* The connection is named so the notification groups with the rest
				of its connection's, and so the Accept and Decline it offers can
				find the transfer they belong to. */
			userInfo: UserNotificationPayload(
				sessionIdentifier: uniqueIdentifier,
				fileTransferIdentifier: identifier,
				fileTransferEventRawValue: Int(type.rawValue)
			)
		)
	}
}
