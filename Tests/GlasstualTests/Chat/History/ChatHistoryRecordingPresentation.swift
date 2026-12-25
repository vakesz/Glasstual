// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual

/// Records what a session tells a transcript about history.
@MainActor
final class ChatHistoryRecordingPresentation: ChatItemPresenting {
	private(set) var states: [MissingServerHistoryState] = []
	private(set) var archived: [ChatLine] = []
	private(set) var printed: [ChatLine] = []
	var newestIdentifier: String?

	let presentationIdentifier = "chat-history-recording-presentation"

	func print(_ line: ChatLine, completionBlock _: PrintedLineCompletion?) {
		printed.append(line)
	}

	func lastPrintedLine() -> ChatLine? {
		nil
	}

	func newestMessageIdentifier(sentBy _: (String) -> Bool) -> String? {
		newestIdentifier
	}

	nonisolated func setTopic(_: String?) {} // nonisolated: pure
	func mark() {}
	func mark(before _: String) {}
	func mark(at _: Date) {}
	func noteReaction(_: String, fromNickname _: String, toMessageIdentifier _: String) {}
	func replacePendingLine(_: ChatLine, reason _: String?) {}
	func prependEarlierChatLines(_: [ChatLine]) {}
	func archiveRecoveredChatLines(_ lines: [ChatLine]) {
		archived += lines
	}

	func noteMissingServerHistory(_ state: MissingServerHistoryState) {
		states.append(state)
	}

	func tearDown(_: ChatItemTeardown) {}
}
