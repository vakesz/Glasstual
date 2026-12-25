// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Notification policy")
struct UserNotificationPolicyTests {
	@Test("A terminating session discards the event")
	func terminatingSessionsAreSilent() {
		#expect(admits(event: .highlight, terminating: true) == false)
	}

	@Test("Our own text is discarded, but our own kick is not")
	func admissionDiscardsLocalText() {
		#expect(admits(event: .highlight, nicknameIsLocalUser: true) == false)
		#expect(admits(event: .kick, nicknameIsLocalUser: true))
	}

	/// Muting a conversation is the whole of the per-conversation setting, and
	/// a file transfer belongs to no conversation, so muting cannot silence it.
	@Test("A muted conversation is refused, and a transfer still asks")
	func mutedConversationsAreRefused() {
		#expect(admits(event: .highlight, muted: true) == false)
		#expect(admits(event: .fileTransferReceiveRequested, muted: true))
	}

	@Test("A muted sender raises nothing, a file transfer included", arguments: UserNotificationEvent.allCases)
	func mutedSendersAreRefused(event: UserNotificationEvent) {
		#expect(admits(event: event, senderIsMuted: true) == false)
		#expect(admits(event: event))
	}

	/// The numbers are stored with delivered notifications, so one that was
	/// delivered by an earlier build still names its event.
	@Test("Stored event numbers do not change")
	func storedRawValues() {
		let expected: [UserNotificationEvent: UInt] = [
			.highlight: 1000, .newPrivateMessage: 1001, .privateMessage: 1004, .privateNotice: 1005,
			.kick: 1006, .invite: 1007, .addressBookMatch: 1010,
			.fileTransferSendSuccessful: 1011, .fileTransferReceiveSuccessful: 1012,
			.fileTransferSendFailed: 1013, .fileTransferReceiveFailed: 1014, .fileTransferReceiveRequested: 1015,
		]
		#expect(Dictionary(uniqueKeysWithValues: UserNotificationEvent.allCases.map { ($0, $0.rawValue) }) == expected)
	}

	private func admits(
		event: UserNotificationEvent,
		terminating: Bool = false,
		nicknameIsLocalUser: Bool = false,
		senderIsMuted: Bool = false,
		muted: Bool = false
	) -> Bool {
		UserNotificationPolicy.admits(UserNotificationAdmissionContext(
			event: event,
			isTerminating: terminating,
			nicknameIsLocalUser: nicknameIsLocalUser,
			senderIsMuted: senderIsMuted,
			conversationIsMuted: muted
		))
	}
}
