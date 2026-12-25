// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("UI shell localized copy")
struct UIShellLocalizationCatalogTests {
	@Test("The reply banner, typing caption and member count agree with what they are given")
	func mainWindowCaptionsFollowTheirArguments() {
		/* "1 users" was the subtitle of every one-member channel; the digits
		 are still grouped the way the reader's locale groups them. */
		#expect(MainWindowTitleContent.memberCount(1) == "1 member")
		#expect(
			MainWindowTitleContent.memberCount(1234)
				== "\(1234.formatted(.number)) members"
		)
		#expect(InputAccessoryView.replyTarget(nil) == "Replying to a message")
		#expect(InputAccessoryView.replyTarget("alice") == "Replying to alice")
		#expect(InputAccessoryView.typingCaption(for: ["alice"]) == "alice is typing…")
		#expect(InputAccessoryView.typingCaption(for: ["alice", "bob"]) == "alice and bob are typing…")
		#expect(InputAccessoryView.typingCaption(for: ["alice", "bob", "carol"]) == "3 people are typing…")
	}
}
