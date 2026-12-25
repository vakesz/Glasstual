// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Netsplit and netjoin summaries", .serialized)
struct ServerSessionNetsplitSummaryTests: ServerSessionHistoryFixture {
	private static let joinLeaveSettingsKey = SettingsKeys.Messages.showJoinLeave.name

	/// The netsplit summary is only printed with join and quit events shown,
	/// so the setting is set for the test and put back afterwards.
	private func withNetsplitSession(
		showingJoinsAndQuits showJoinLeave: Bool,
		_ body: (TestServerSession) throws -> Void
	) rethrows {
		let defaults = GlasstualUserDefaults.container
		let original = defaults.object(forKey: Self.joinLeaveSettingsKey)
		defer {
			if let original {
				defaults.set(original, forKey: Self.joinLeaveSettingsKey)
			} else {
				defaults.removeObject(forKey: Self.joinLeaveSettingsKey)
			}
		}

		defaults.set(showJoinLeave, forKey: Self.joinLeaveSettingsKey)

		let session = TestServerSession()
		session.enableCapability(.batch)
		session.setConnectionTransportForTesting(.connected)
		session.forwardsProcessedMessages = true

		try body(session)
	}

	@Test("With join and quit events hidden the netsplit still updates the member list")
	func netsplitSummaryIsHiddenWithJoinsAndQuits() throws {
		try withNetsplitSession(showingJoinsAndQuits: false) { session in
			try withChannel(named: "#chat", on: session) { channel in
				channel.activate()
				try feed([":alice!u@h JOIN #chat"], to: session)
				let linesBefore = session.printedLines.count

				try feed([
					":irc.example.net BATCH +ns netsplit irc.hub irc.leaf",
					"@batch=ns :alice!u@h QUIT :irc.hub irc.leaf",
					":irc.example.net BATCH -ns",
				], to: session)

				#expect(channel.memberExists("alice") == false)
				#expect(session.printedLines.count == linesBefore)
			}
		}
	}

	@Test("A collapsed channel keeps admitted events when global events are off")
	func collapsedChannelKeepsEventsWithGlobalEventsOff() throws {
		try withNetsplitSession(showingJoinsAndQuits: false) { session in
			session.config.ignoreList = [AddressBookEntry.newIgnoreEntry(forHostmask: "bob!*@*")]
			try withChannel(named: "#chat", on: session) { channel in
				var config = channel.config
				config.generalEventMessageDisplay = .collapse
				channel.updateConfig(config)
				channel.activate()
				let linesBeforeJoin = session.printedLines.count
				try feed([":alice!u@h JOIN #chat", ":bob!u@h JOIN #chat"], to: session)

				#expect(session.printedLines.count == linesBeforeJoin + 1)
				let linesBeforeSplit = session.printedLines.count
				try feed([
					":irc.example.net BATCH +ns netsplit irc.hub irc.leaf",
					"@batch=ns :alice!u@h QUIT :irc.hub irc.leaf",
					"@batch=ns :bob!u@h QUIT :irc.hub irc.leaf",
					":irc.example.net BATCH -ns",
				], to: session)

				let newLines = printedLines(from: linesBeforeSplit, on: session)
				#expect(newLines.count == 1)
				#expect((newLines.first?["messageBody"] as? String)?.contains("alice") == true)
				#expect((newLines.first?["messageBody"] as? String)?.contains("bob") == false)
				#expect(channel.memberExists("alice") == false)
				#expect(channel.memberExists("bob") == false)
			}
		}
	}

	@Test("A netsplit batch prints one summary line and takes its users out of the channel")
	func netsplitBatchProducesOneSummaryLineAndUpdatesMembers() throws {
		try withNetsplitSession(showingJoinsAndQuits: true) { session in
			try withChannel(named: "#chat", on: session) { channel in
				channel.activate()

				try feed([
					":alice!u@h JOIN #chat",
					":bob!u@h JOIN #chat",
					":carol!u@h JOIN #chat",
				], to: session)

				#expect(channel.memberExists("alice"))
				#expect(channel.memberExists("bob"))
				#expect(channel.memberExists("carol"))

				var linesBefore = session.printedLines.count
				try feed([
					":irc.example.net BATCH +ns netsplit irc.hub irc.leaf",
					"@batch=ns :alice!u@h QUIT :irc.hub irc.leaf",
					"@batch=ns :bob!u@h QUIT :irc.hub irc.leaf",
					":irc.example.net BATCH -ns",
				], to: session)

				#expect(channel.memberExists("alice") == false)
				#expect(channel.memberExists("bob") == false)
				#expect(channel.memberExists("carol"))

				var newLines = printedLines(from: linesBefore, on: session)
				#expect(newLines.count == 1)
				#expect(
					newLines.first?["messageBody"] as? String
						== "Netsplit between \u{2}irc.hub\u{2} and \u{2}irc.leaf\u{2}: 2 users left (alice, bob)"
				)
				#expect((newLines.first?["lineType"] as? NSNumber)?.uintValue == ChatLineKind.quit.rawValue)
				#expect(newLines.first?["channel"] as? Conversation === channel)

				linesBefore = session.printedLines.count
				try feed([
					":irc.example.net BATCH +nj netjoin irc.hub irc.leaf",
					"@batch=nj :alice!u@h JOIN #chat",
					"@batch=nj :bob!u@h JOIN #chat",
					":irc.example.net BATCH -nj",
				], to: session)

				#expect(channel.memberExists("alice"))
				#expect(channel.memberExists("bob"))

				newLines = printedLines(from: linesBefore, on: session)
				#expect(newLines.count == 1)
				#expect(
					newLines.first?["messageBody"] as? String
						== "Netjoin between \u{2}irc.hub\u{2} and \u{2}irc.leaf\u{2}: 2 users rejoined (alice, bob)"
				)
				#expect((newLines.first?["lineType"] as? NSNumber)?.uintValue == ChatLineKind.join.rawValue)
			}
		}
	}

	@Test("A netsplit summary names ten users and counts the rest")
	func netsplitSummaryListsAtMostTenNicknames() throws {
		try withNetsplitSession(showingJoinsAndQuits: true) { session in
			try withChannel(named: "#chat", on: session) { channel in
				channel.activate()

				let joins = (1 ... 12).map { ":user\($0)!u@h JOIN #chat" }
				var quits = [":irc.example.net BATCH +ns netsplit irc.hub irc.leaf"]
				quits.append(contentsOf: (1 ... 12).map { "@batch=ns :user\($0)!u@h QUIT :split" })
				quits.append(":irc.example.net BATCH -ns")

				try feed(joins, to: session)
				let linesBefore = session.printedLines.count
				try feed(quits, to: session)

				#expect(session.printedLines.count == linesBefore + 1)
				#expect(
					(session.printedLines.lastObject as? [String: Any])?["messageBody"] as? String
						== "Netsplit between \u{2}irc.hub\u{2} and \u{2}irc.leaf\u{2}: 12 users left " +
						"(user1, user2, user3, user4, user5, user6, user7, user8, user9, user10, … and 2 more)"
				)
				#expect(channel.memberExists("user1") == false)
				#expect(channel.memberExists("user12") == false)
			}
		}
	}
}
