// Copyright (c) 2010 - 2019 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Command catalog")
struct CommandIndexTests {
	@Test("A command that does not exist resolves to nothing")
	func unknownCommandsResolveToNil() {
		#expect(RemoteCommand(wireName: "not-a-command") == nil)
		#expect(LocalCommand(typedName: "not-a-command") == nil)
	}

	@Test("An action goes out as PRIVMSG but never matches an inbound line")
	func actionSharesThePrivmsgWireName() {
		#expect(RemoteCommand.privmsgAction.wireName == "PRIVMSG")
		#expect(RemoteCommand(wireName: "PRIVMSG") == .privmsg)
	}

	@Test("Completion follows script visibility and dispatch precedence")
	func completionCandidatesRespectDispatch() throws {
		let candidates = CommandIndex.candidates(
			includingDeveloperCommands: false,
			scriptCommands: ["JOIN", "whowas", "Weather", "weather", "bad name", "recv"]
		)
		#expect(try #require(candidates.first { $0.name == "join" }).isScript == false)
		#expect(try #require(candidates.first { $0.name == "whowas" }).isScript)
		#expect(candidates.filter { $0.name == "weather" }.count == 1)
		#expect(candidates.contains { $0.name == "bad name" } == false)
		#expect(candidates.contains { $0.name == "recv" } == false)
	}
}
