// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The sender of a line as the conversation writes nicknames.
nonisolated extension ChatLine {
	@MainActor
	func formattedNickname(in conversation: Conversation?) -> String? {
		formattedNickname(in: conversation, with: nil)
	}

	@MainActor
	func formattedNickname(in conversation: Conversation?, with format: String?) -> String? {
		guard let nickname else {
			return nil
		}

		if format == nil, let decorated = decoratedNicknameForLineType(nickname) {
			return decorated
		}

		return conversation?.associatedSession?.formatNickname(nickname, in: conversation, withFormat: format)
	}

	/// Actions and notices carry their own decoration instead of the theme format.
	private func decoratedNicknameForLineType(_ nickname: String) -> String? {
		switch lineType {
		case .action:
			String(format: ChatLineFormat.actionNickname, nickname)
		case .notice:
			String(format: ChatLineFormat.noticeNickname, nickname)
		default:
			nil
		}
	}
}
