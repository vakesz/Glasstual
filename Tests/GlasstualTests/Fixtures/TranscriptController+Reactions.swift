// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol

/// Reactions that happen now, spelled the way a test reads best.
extension TranscriptController {
	func noteReaction(_ emoji: String, fromNickname nickname: String, toMessageIdentifier identifier: String) {
		noteReaction(ReactionUpdate(action: .reaction(.added(emoji)), nickname: nickname), toMessageIdentifier: identifier)
	}

	func noteReactionWithdrawal(_ emoji: String, fromNickname nickname: String, toMessageIdentifier identifier: String) {
		noteReaction(ReactionUpdate(action: .reaction(.withdrawn(emoji)), nickname: nickname), toMessageIdentifier: identifier)
	}
}
