// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension ServerSession: CallerIDHost {
	/// The conversation caller ID prints and asks in, or `nil` for the console.
	private var callerNoticeConversation: Conversation? {
		guard environment.settings.locationToSendNotices == .selectedConversation else { return nil }
		return output?.selectedConversation(on: self)
	}

	func printCallerNotice(_ text: String) {
		if let conversation = callerNoticeConversation {
			printDebugInformation(text, in: conversation)
		} else {
			printDebugInformation(toConsole: text)
		}
	}

	func askToAccept(_ nickname: String, answered: @escaping @MainActor (Bool) -> Void) {
		let request = AlertRequest(
			title: String(localized: .IRC.callerIdTitle(nickname)),
			body: String(localized: .IRC.callerIdBody(nickname)),
			defaultButton: String(localized: .Prompts.actionTitleForAcceptingAccept),
			alternateButton: String(localized: .IRC.callerIdIgnore),
			keywords: [.default: .accept, .alternate: .ignore],
			isConversationOnly: true
		)
		requestAnswer(
			request, in: callerNoticeConversation, unattended: .alternate, revealsMainWindow: false
		) { _, answer in
			answered(answer.response == .default)
		}
	}
}
