// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Something that happened which a person may want to hear about.

 The raw values are stored with delivered notifications, so they stay as they
 are. */
nonisolated enum UserNotificationEvent: UInt, CaseIterable, Sendable {
	case highlight = 1000
	case newPrivateMessage = 1001
	/// A message in a channel set to notify about all of them.
	case channelMessage = 1002
	case privateMessage = 1004
	case privateNotice = 1005
	case kick = 1006
	case invite = 1007
	case addressBookMatch = 1010
	case fileTransferSendSuccessful = 1011
	case fileTransferReceiveSuccessful = 1012
	case fileTransferSendFailed = 1013
	case fileTransferReceiveFailed = 1014
	case fileTransferReceiveRequested = 1015

	/// A file transfer asks a question only a notification can put in front of
	/// the person, so it notifies whatever else is switched off.
	var isFileTransfer: Bool {
		switch self {
		case .fileTransferSendSuccessful, .fileTransferReceiveSuccessful, .fileTransferSendFailed,
		     .fileTransferReceiveFailed, .fileTransferReceiveRequested:
			true
		default:
			false
		}
	}

	/** What the event is called.

	 A notification that is not someone speaking carries this as its title. */
	var title: LocalizedStringResource {
		switch self {
		case .addressBookMatch: .ChatNotifications.typeAddressBook
		case .invite: .ChatNotifications.typeChannelInvitation
		case .kick: .ChatNotifications.typeKicked
		case .newPrivateMessage: .ChatNotifications.typeNewPrivateMessage
		case .privateMessage: .ChatNotifications.typePrivateMessage
		case .privateNotice: .ChatNotifications.typePrivateNotice
		case .highlight: .ChatNotifications.typeHighlight
		case .channelMessage: .ChatNotifications.typeChannelMessage
		case .fileTransferSendSuccessful: .ChatNotifications.typeFileTransferSendSuccessful
		case .fileTransferReceiveSuccessful: .ChatNotifications.typeFileTransferReceiveSuccessful
		case .fileTransferSendFailed: .ChatNotifications.typeFileTransferSendFailed
		case .fileTransferReceiveFailed: .ChatNotifications.typeFileTransferReceiveFailed
		case .fileTransferReceiveRequested: .ChatNotifications.typeFileTransferRequest
		}
	}

	/// The sentence under a file transfer notification's heading.
	func fileTransferBody(filename: String, byteCount: UInt64) -> String? {
		let size = LocalizedByteCount.formatted(byteCount)

		return switch self {
		case .fileTransferSendSuccessful:
			String(localized: .ChatNotifications.bodyFileTransferSendSuccessful(filename, size))
		case .fileTransferReceiveSuccessful:
			String(localized: .ChatNotifications.bodyFileTransferReceiveSuccessful(filename, size))
		case .fileTransferSendFailed:
			String(localized: .ChatNotifications.bodyFileTransferSendFailed(filename))
		case .fileTransferReceiveFailed:
			String(localized: .ChatNotifications.bodyFileTransferReceiveFailed(filename))
		case .fileTransferReceiveRequested:
			String(localized: .ChatNotifications.bodyFileTransferRequest(filename, size))
		default:
			nil
		}
	}
}
