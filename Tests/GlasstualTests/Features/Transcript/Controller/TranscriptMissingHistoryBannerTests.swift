// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
import Testing

/// The banner over a conversation missing messages: it follows the session,
/// and its action asks the session to fill the gap.
@MainActor
@Suite("Missing history banner", .serialized)
struct TranscriptMissingHistoryBannerTests {
	@Test("Loading asks the conversation's session to fill its gap")
	func loadAsksTheSession() throws {
		let session = TestServerSession(configDictionary: ["nickname": "me"])
		session.setConnectionTransportForTesting(.connected)
		session.enableCapability([.batch, .serverTime, .messageTags, .labeledResponse])
		session.isLoggedIn = true
		let conversation = try #require(session.findConversationOrCreate("#gap"))
		conversation.activate()
		session.enableCapability(.chatHistory)
		let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
		                        styleMask: .borderless, backing: .buffered, defer: false)
		let controller = TranscriptController(
			item: conversation,
			in: window,
			settings: AppServices.transcriptSettings,
			scrollback: Scrollback.shared
		)
		conversation.presentation = controller
		defer {
			controller.tearDown(.preservingRemoval)
			session.stopAllTimers()
		}
		session.chatHistory.requests.recordGap(ChatHistoryGap(
			after: ChatHistoryPosition(messageIdentifier: "a"),
			before: ChatHistoryPosition(messageIdentifier: "z")
		), in: conversation)

		controller.loadMissingServerHistory()

		let sent = (session.sentLines as NSArray).compactMap { $0 as? String }
		#expect(sent.last?.hasSuffix("CHATHISTORY BETWEEN #gap msgid=a msgid=z 100") == true)
		#expect(controller.historyRecovery.missingServerHistory == .loading)
	}
}
