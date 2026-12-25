// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** Caller ID: the people user mode `+g` held a message back from, the cards
 about them, and `/accept`. */
@MainActor
@Suite("Caller ID", .timeLimit(.minutes(1)))
struct CallerIDTests {
	private func session(answersManually: Bool = true) throws -> TestServerSession {
		let session = try makeMetadataSession(offer: "batch", joined: false)
		session.recordedOutput.answersManually = answersManually
		return session
	}

	private func notice(from nickname: String, address: String = "user@host") -> String {
		":irc.example.net 718 ada \(nickname) \(address) :is messaging you, and you have +g"
	}

	private func accepts(_ session: TestServerSession) -> [String] {
		session.wireLines.filter { $0.hasPrefix("ACCEPT") }
	}

	/// Waits for the cards asked so far to be on screen.
	private func untilAsked(_ count: Int, on session: TestServerSession) async throws {
		try await Eventually.until("\(count) cards") { session.recordedOutput.presentedAlertCompletions.count == count }
	}

	private func untilHandled(_ session: TestServerSession) async throws {
		try await Eventually.until("the answers") { session.scheduled.confirmations.isEmpty }
	}

	@Test("The card is about the sender, is never an alert and goes with the connection")
	func card() async throws {
		let session = try session()
		session.socket = Connection(config: ConnectionConfig(), onSession: session)

		try session.receive(notice(from: "peer"))
		try await untilAsked(1, on: session)

		let request = try #require(session.recordedOutput.presentedAlerts.first)
		#expect(session.printedBodies.last?.contains("/accept peer") == true)
		#expect(request.title.contains("peer"))
		#expect(request.isConversationOnly)
		#expect(request.sensitivity == .routine)
		#expect(session.recordedOutput.presentedScopes.first?.connection != nil)
		#expect(session.recordedOutput.presentedScopes.first?.revealsMainWindow == false)
		#expect(accepts(session).isEmpty)
	}

	@Test("Accept sends ACCEPT once, and Ignore sends nothing", arguments: [(AlertResponse.default, ["ACCEPT peer"]), (.alternate, [])])
	func answers(_ response: AlertResponse, lines: [String]) async throws {
		let session = try session(answersManually: false)
		session.recordedOutput.responseAnswer = response

		try session.receive(notice(from: "peer"))
		try await untilHandled(session)
		try session.receive(notice(from: "PEER"))
		try await untilHandled(session)

		#expect(accepts(session) == lines)
		#expect(session.recordedOutput.presentedAlerts.count == 1)
	}

	@Test("One card per nickname under the server's casemapping")
	func casemapping() async throws {
		let session = try session()

		try session.receive(notice(from: "peer[1]"))
		try session.receive(notice(from: "PEER{1}"))
		try session.receive(notice(from: "other"))
		try await untilAsked(2, on: session)

		#expect(session.recordedOutput.presentedAlerts.count == 2)
	}

	@Test("At most three cards wait, everyone is printed, and an answer makes room")
	func openLimit() async throws {
		let session = try session()

		for nickname in ["a1", "b2", "c3", "d4", "e5"] {
			try session.receive(notice(from: nickname))
		}
		try await untilAsked(3, on: session)
		#expect(session.scheduled.confirmations.count == 3)
		#expect(session.printedBodies.contains { $0.contains("/accept e5") })

		session.recordedOutput.presentedAlertCompletions[0](AlertOutcome(response: .alternate, isSuppressed: false))
		try await Eventually.until("the answer") { session.scheduled.confirmations.count == 2 }
		try session.receive(notice(from: "d4"))
		try await untilAsked(4, on: session)
	}

	@Test(
		"A name that is not one nickname is never offered or accepted",
		arguments: ["a,b", "-peer", "*", "#chan", "pe\u{02}er", "pe\u{202E}er", "pe\u{200B}er", "nick!user"]
	)
	func hostileNames(_ nickname: String) throws {
		let session = try session()

		try session.receive(notice(from: nickname))
		/* Typed, a comma separates two names. */
		if nickname.contains(",") == false {
			session.callerID.perform("fine,-\(nickname)")
		}

		#expect(session.scheduled.confirmations.isEmpty)
		#expect(session.printedBodies.contains { $0.contains("/accept \(nickname)") } == false)
		#expect(accepts(session).isEmpty)
	}

	@Test("Nothing typed can add a second line")
	func injection() throws {
		let session = try session()

		session.callerID.perform("peer\r\nQUIT :bye")

		#expect(session.wireLines.allSatisfy { $0.contains("\r") == false && $0.contains("\n") == false })
		#expect(session.wireLines.contains { $0.hasPrefix("QUIT") } == false)
		#expect(accepts(session).isEmpty)
	}

	@Test("The sender's address is cleaned before it is printed")
	func address() throws {
		let session = try session()

		try session.receive(notice(from: "peer", address: "us\u{202E}er@\u{02}host"))

		#expect(session.printedBodies.last?.contains("(user@host)") == true)
	}

	@Test(
		"/accept takes nicknames, removals and the list",
		arguments: [("peer", "ACCEPT peer"), ("peer other", "ACCEPT peer,other"), ("-peer", "ACCEPT -peer"), ("*", "ACCEPT *")]
	)
	func command(_ arguments: String, line: String) throws {
		let session = try session()

		session.sendCommand("accept \(arguments)")

		#expect(accepts(session) == [line])
	}

	@Test("A line too long for the wire is refused whole")
	func overlongCommand() throws {
		let session = try session()

		session.callerID.perform((0 ..< 100).map { "peer\($0)" }.joined(separator: " "))

		#expect(accepts(session).isEmpty)
		#expect(session.printedBodies.last == String(localized: .IRC.oneOrMoreArgumentsAreNot))
	}

	@Test("Accepting a waiting card after typing /accept sends nothing more")
	func typedWhileCardWaits() async throws {
		let session = try session()
		try session.receive(notice(from: "peer"))
		try await untilAsked(1, on: session)

		session.callerID.perform("peer")
		session.recordedOutput.presentedAlertCompletions[0](AlertOutcome(response: .default, isSuppressed: false))
		try await untilHandled(session)

		#expect(accepts(session) == ["ACCEPT peer"])
	}

	@Test("An answer that comes after the connection ended sends nothing")
	func staleAnswer() async throws {
		let session = try session()
		try session.receive(notice(from: "peer"))
		try await untilAsked(1, on: session)

		session.callerID.connectionDidReset()
		session.recordedOutput.presentedAlertCompletions[0](AlertOutcome(response: .default, isSuppressed: false))
		try await untilHandled(session)

		#expect(accepts(session).isEmpty)
	}
}
