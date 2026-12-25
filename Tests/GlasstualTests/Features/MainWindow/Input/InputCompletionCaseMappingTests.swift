// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
private final class CaseMappingCompletionWindow: InputCompletionWindow {
	var inputTextField: InputField!
	var selectedSession: ServerSession?
	var selectedConversation: Conversation?
}

/// A nickname is completed under the casemapping the server advertised, because
/// that is the rule the server applies when it decides two names are the same.
@MainActor
@Suite("Input completion casemapping", .serialized)
struct InputCompletionCaseMappingTests {
	/// Types `typed` into a field of a channel that holds `nicknames`, completes
	/// once and answers what the field then holds.
	private func completed(
		_ typed: String,
		among nicknames: [String],
		casemapping: String?,
		kind: String = "#chat"
	) -> String {
		let session = TestServerSession()
		if let casemapping {
			session.apply(session.supportInfo.processConfigurationData("CASEMAPPING=\(casemapping)"))
		}
		let channel = Conversation(config: ConversationConfig(name: kind))
		channel.associatedSession = session
		channel.activate()
		for nickname in nicknames {
			channel.addUser(session.findUserOrCreate(nickname))
		}
		let host = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
			styleMask: .borderless, backing: .buffered, defer: false
		)
		let textField = InputField(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
		host.contentView?.addSubview(textField)
		let window = CaseMappingCompletionWindow()
		window.selectedSession = session
		window.selectedConversation = channel
		window.inputTextField = textField
		textField.stringValue = typed
		textField.setSelectedRange(NSRange(location: (typed as NSString).length, length: 0))
		InputCompletion(window: window).complete(movingForward: true)
		return textField.string
	}

	struct Attempt: Sendable {
		let typed: String
		let nickname: String
		let casemapping: String?
		let completes: Bool
	}

	/// A session that advertised no casemapping uses rfc1459, under which a
	/// bracket and a brace are the same letter.
	@Test("A nickname completes when the casemapping says the typed text is its beginning", arguments: [
		Attempt(typed: "[a", nickname: "{abc", casemapping: "rfc1459", completes: true),
		Attempt(typed: "[a", nickname: "{abc", casemapping: nil, completes: true),
		Attempt(typed: "[a", nickname: "{abc", casemapping: "ascii", completes: false),
		Attempt(typed: "ál", nickname: "Álice", casemapping: "rfc7613", completes: true),
		Attempt(typed: "ál", nickname: "Álice", casemapping: "ascii", completes: false),
		Attempt(typed: "AL", nickname: "alice", casemapping: "rfc1459", completes: true),
	])
	func completionFollowsTheCaseMapping(_ attempt: Attempt) {
		let text = completed(attempt.typed, among: [attempt.nickname], casemapping: attempt.casemapping)

		if attempt.completes {
			#expect(text.hasPrefix(attempt.nickname))
		} else {
			#expect(text == attempt.typed)
		}
	}
}
