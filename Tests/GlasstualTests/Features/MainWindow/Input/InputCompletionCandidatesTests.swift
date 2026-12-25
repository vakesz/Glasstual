// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@Suite("Input completion candidates")
@MainActor
struct InputCompletionCandidatesTests {
	private let session = TestServerSession()

	private func makeChannel(_ nicknames: [String]) -> Conversation {
		let channel = Conversation(config: ConversationConfig(name: "#chat"))
		channel.associatedSession = session
		channel.activate()
		for nickname in nicknames {
			channel.addUser(session.findUserOrCreate(nickname))
		}
		return channel
	}

	private func nicknames(in channel: Conversation, completing pattern: String) -> [String] {
		InputCompletionCandidates.nicknames(
			of: channel.memberList,
			completing: pattern,
			caseMapping: .rfc1459,
			favoringServerStaff: false,
			otherNames: ["Glasstual", "Libera"]
		)
	}

	@Test("Commands are offered alphabetically, and none for a bare slash")
	func commandsAreAlphabetical() {
		let names = ["whois", "join", "who", "me"]

		#expect(InputCompletionCandidates.commands(names, completing: "W") == ["who", "whois"])
		#expect(InputCompletionCandidates.commands(names, completing: "").isEmpty)
	}

	@Test("The selected channel is offered first, the others in the order given")
	func selectedChannelComesFirst() {
		func channels(completing pattern: String) -> [String] {
			InputCompletionCandidates.channelNames(
				selected: "#swift",
				others: ["#apple", "#SWIFT", "#irc"],
				completing: pattern,
				caseMapping: .rfc1459
			)
		}

		#expect(channels(completing: "#") == ["#swift", "#apple", "#irc"])
		#expect(channels(completing: "").isEmpty)
	}

	@Test("An empty word offers the members only, the heaviest one first")
	func emptyWordOffersMembersOnly() {
		let channel = makeChannel(["carol", "alice", "Bob"])

		#expect(nicknames(in: channel, completing: "") == ["alice", "Bob", "carol"])

		channel.recordConversation(with: "carol", direction: .incoming)

		#expect(nicknames(in: channel, completing: "") == ["carol", "alice", "Bob"])
	}

	@Test("A typed word also reaches decorated nicknames, the services and the other names")
	func typedWordReachesMoreNames() {
		let channel = makeChannel(["_chad_", "carol"])

		#expect(Set(nicknames(in: channel, completing: "c")) == ["_chad_", "carol", "ChanServ"])
		#expect(nicknames(in: channel, completing: "c").last == "ChanServ")
		#expect(nicknames(in: channel, completing: "gl") == ["Glasstual"])
		#expect(nicknames(in: channel, completing: "lib") == ["Libera"])
	}
}
