// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Behaviour corpus for the command catalog.
///
/// Every fact a command carries — its wire name, its documented syntax, the
/// fewest arguments it takes and where its trailing parameter starts — is
/// declared once, so these tests pin the catalog against the
/// lines it produces rather than against a second copy of the table.
@MainActor
struct CommandIndexCorpusTests {
	@Test
	func everyLocalCommandResolvesFromItsName() {
		for command in LocalCommand.allCases {
			#expect(LocalCommand(typedName: command.rawValue) == command)
			#expect(LocalCommand(typedName: command.displayName) == command)
			#expect(command.displayName == command.rawValue.uppercased())
		}
	}

	/// An inbound line is matched against the raw value, so every remote
	/// command has to spell a legal wire name — except the one the session only
	/// ever sends.
	@Test
	func everyRemoteCommandResolvesFromItsWireName() {
		for command in RemoteCommand.allCases where command != .privmsgAction {
			#expect(RemoteCommand(wireName: command.rawValue) == command)
			#expect(RemoteCommand(wireName: command.wireName) == command)
			#expect(command.rawValue.contains(" ") == false)
		}

		#expect(RemoteCommand.privmsgAction.rawValue.contains(" "))
	}

	@Test("Usage is the typed name, followed by the arguments the descriptor names")
	func usageFollowsTheDescriptor() {
		for command in LocalCommand.allCases {
			guard let syntax = command.descriptor.syntax else {
				#expect(command.usage == "/" + command.rawValue)
				#expect(command.descriptor.minimumArguments == 0, "\(command.rawValue)")
				continue
			}
			#expect(command.usage == "/\(command.rawValue) \(String(localized: syntax))")
		}
	}

	@Test("The fewest arguments follow the documented syntax", arguments: [
		(LocalCommand.kick, 1), (.away, 0), (.msg, 2), (.ctcp, 2), (.join, 0), (.monitor, 1), (.unignore, 0),
	])
	func minimumArguments(command: LocalCommand, minimum: Int) {
		#expect(command.descriptor.minimumArguments == minimum)
	}

	/// The developer-mode commands are hidden from completion, but still
	/// resolve, so the dispatcher can refuse them with a message instead of
	/// forwarding them to the server.
	@Test(arguments: ["recv", "tage", "join_random"])
	func developerCommandsAreHiddenByDefault(name: String) throws {
		let command = try #require(LocalCommand(typedName: name))

		#expect(command.isDeveloperModeOnly)
		#expect(CommandIndex.candidates(includingDeveloperCommands: false, scriptCommands: [])
			.contains { $0.name == command.rawValue } == false)
	}

	@Test
	func onlyDeveloperCommandsAreHidden() {
		let offered = Set(CommandIndex.candidates(includingDeveloperCommands: false, scriptCommands: []).map(\.name))
		let expected = Set(
			LocalCommand.allCases
				.filter { $0.isDeveloperModeOnly == false }
				.map(\.rawValue)
		)

		#expect(offered == expected)
	}

	/// Commands with a handler name its group; the rest are forwarded to a user
	/// script or to the server as the user typed them.
	@Test
	func everyHandledCommandNamesItsGroup() {
		#expect(LocalCommand.dcc.group == .directChat)
		#expect(LocalCommand.msg.group == .message)
		#expect(LocalCommand.unignore.group == .configuration)
		#expect(LocalCommand.timer.group == .timer)
		#expect(LocalCommand.kickban.group == .moderation)
		#expect(LocalCommand.modeShortcut.group == .mode)
		#expect(LocalCommand.deop.group == .mode)
		#expect(LocalCommand.goto.group == .window)
		#expect(LocalCommand.invite.group == .lifecycle)
		#expect(LocalCommand.setqueryname.group == .conversation)
		#expect(LocalCommand.topicShortcut.group == .conversation)
		#expect(LocalCommand.raw.group == .raw)
		#expect(LocalCommand.mylag.group == .information)

		let forwarded = LocalCommand.allCases.filter { $0.group == .forwarded }.map(\.rawValue)

		#expect(forwarded.sorted() == ["pass", "whowas"])
	}

	// MARK: - Trailing parameters

	@Test
	func theTrailingParameterDrivesTheOutgoingLine() throws {
		#expect(
			try SendingMessage.string(command: .privmsg, arguments: ["#chat", "hello there"])
				== "PRIVMSG #chat :hello there"
		)
		#expect(
			try SendingMessage.string(command: .kick, arguments: ["#chat", "alice", "bye now"])
				== "KICK #chat alice :bye now"
		)
		#expect(
			try SendingMessage.string(command: .user, arguments: ["user", "0", "*", "real name"])
				== "USER user 0 * :real name"
		)
		/* PASS declares no position, so nothing before the last argument gets a
		 colon — but a last argument holding a space still needs the trailing
		 marker to survive the wire as one token. */
		#expect(try SendingMessage.string(command: .pass, arguments: ["a b"]) == "PASS :a b")
		#expect(try SendingMessage.string(command: .join, arguments: ["#chat"]) == "JOIN #chat")
	}

	/// A command that never takes a trailing parameter takes each of its
	/// parameters as its own wire token.
	@Test(arguments: [
		RemoteCommand.join, .mode, .who, .whois, .ping, .pong, .cap, .authenticate,
	])
	func commandsWithoutATrailingParameterSaySo(command: RemoteCommand) {
		#expect(command.trailingParameter == .never)
	}

	@Test
	func aDeclaredPositionIsWithinReach() {
		for command in RemoteCommand.allCases {
			guard case let .startsAtArgument(position) = command.trailingParameter else { continue }

			#expect((0 ... 3).contains(position), "\(command.rawValue)")
		}
	}
}
