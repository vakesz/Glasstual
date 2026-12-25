// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Records the reactions a conversation's view was told about.
@MainActor
private final class ReactionRecordingPresentation: ChatItemPresenting {
	struct Reaction: Equatable {
		let change: ReactionChange
		let nickname: String
		let message: String
	}

	private(set) var reactions: [Reaction] = []
	/// The old and the new name of each person who changed nickname.
	private(set) var renames: [[String]] = []

	let presentationIdentifier = "reaction-recording-presentation"

	func print(_: ChatLine, completionBlock _: PrintedLineCompletion?) {}
	func lastPrintedLine() -> ChatLine? {
		nil
	}

	func setTopic(_: String?) {}
	func mark() {}
	func mark(before _: String) {}
	func mark(at _: Date) {}
	func noteReaction(_ update: ReactionUpdate, toMessageIdentifier identifier: String) {
		guard case let .reaction(change) = update.action else { return }
		reactions.append(Reaction(change: change, nickname: update.nickname, message: identifier))
	}

	func noteReactorRenamed(_ update: ReactionUpdate) {
		guard case let .renamed(nickname) = update.action else { return }
		renames.append([update.nickname, nickname])
	}

	func prependEarlierChatLines(_: [ChatLine]) {}
	func tearDown(_: ChatItemTeardown) {}
}

@MainActor
@Suite("Reactions on the wire")
struct ServerSessionReactionTests {
	private let session: TestServerSession
	private let channel: Conversation
	private let presentation = ReactionRecordingPresentation()

	init() throws {
		session = TestServerSession(configDictionary: ["nickname": "me", "username": "me"])
		session.setConnectionTransportForTesting(.connected)
		session.userNickname = "me"
		session.markAsLoggedIn()
		session.enableCapability(.messageTags)
		channel = try #require(session.findConversationOrCreate("#chan"))
		channel.activate()
		channel.presentation = presentation
	}

	private var tagMessages: [Message] {
		session.sentLines.compactMap { $0 as? String }
			.filter { $0.contains("TAGMSG") }
			.compactMap { Message(line: $0, on: session) }
	}

	private func receive(_ line: String) throws {
		try session.receiveTagMessage(#require(Message(line: line, on: session)))
	}

	@Test("Withdrawing sends the unreact tag with the message it answers, and is shown at once")
	func withdrawalIsSentAndApplied() throws {
		#expect(session.withdrawReaction("👍", fromMessageIdentifier: "msg-1", in: channel))

		let sent = try #require(tagMessages.first)
		#expect(tagMessages.count == 1)
		#expect(sent.params == ["#chan"])
		#expect(sent.messageTags == ["+draft/unreact": "👍", "+reply": "msg-1", "+draft/reply": "msg-1"])
		#expect(presentation.reactions == [.init(change: .withdrawn("👍"), nickname: "me", message: "msg-1")])
	}

	@Test("Where the server denies the unreact tag, nothing is sent or shown")
	func deniedWithdrawalChangesNothing() {
		session.supportInfo.processConfigurationData("CLIENTTAGDENY=draft/unreact")

		#expect(session.withdrawReaction("👍", fromMessageIdentifier: "msg-1", in: channel) == false)
		#expect(tagMessages.isEmpty)
		#expect(presentation.reactions.isEmpty)
		#expect(session.sendReaction("👍", toMessageIdentifier: "msg-1", in: channel))
	}

	@Test("Received reactions and withdrawals reach the view, from others and echoed")
	func receivedChangesReachTheView() throws {
		try receive("@+draft/react=👍;+draft/reply=msg-1 :alice!u@h TAGMSG #chan")
		try receive("@+draft/unreact=👍;+reply=msg-1 :alice!u@h TAGMSG #chan")
		try receive("@+draft/unreact=👍;+reply=msg-2 :me!u@h TAGMSG #chan")

		#expect(presentation.reactions == [
			.init(change: .added("👍"), nickname: "alice", message: "msg-1"),
			.init(change: .withdrawn("👍"), nickname: "alice", message: "msg-1"),
			.init(change: .withdrawn("👍"), nickname: "me", message: "msg-2"),
		])
	}

	@Test("Somebody who changes nickname keeps their reactions, and a replayed change is not one")
	func renameReachesTheView() throws {
		var replayed = try #require(Message(line: ":carol!u@h NICK carla", on: session))
		replayed.isReplayed = true
		session.receiveNick(replayed)
		try session.receiveNick(#require(Message(line: ":alice!u@h NICK alicia", on: session)))

		#expect(presentation.renames == [["alice", "alicia"]])
	}

	@Test("A message with both tags, or one that answers nothing, is ignored", arguments: [
		"@+draft/react=👍;+draft/unreact=👍;+reply=msg-1 :alice!u@h TAGMSG #chan",
		"@+draft/unreact=👍 :alice!u@h TAGMSG #chan",
	])
	func ambiguousChangeIsIgnored(line: String) throws {
		try receive(line)

		#expect(presentation.reactions.isEmpty)
	}
}
