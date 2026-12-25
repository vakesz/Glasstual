// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("Conversation kinds")
struct ConversationKindTests {
	@Test("Conversation kind raw values are the ones stored configs carry")
	func conversationKindRawValuesRemainStable() {
		#expect(ConversationKind.channel.rawValue == 0)
		#expect(ConversationKind.direct.rawValue == 1)
		#expect(ConversationKind.console.rawValue == 2)
		#expect(ConversationKind.directChat.rawValue == 3)
	}
}
