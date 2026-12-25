// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Which nickname going away and coming back ask the server for.
@MainActor
@Suite("Away nickname")
struct AwayStatusTests {
	private func session(awayNickname: String) -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "alice", "awayNickname": awayNickname])
		session.setConnectionTransportForTesting(.connected)
		session.markAsLoggedIn()
		session.userNickname = "alice"
		return session
	}

	private func nicknameLines(_ session: TestServerSession) -> [String] {
		session.sentLines.compactMap { $0 as? String }.filter { $0.hasPrefix("NICK ") }
	}

	@Test("A second away message keeps the nickname to come back to")
	func repeatedAwayKeepsTheFirstNickname() {
		let session = session(awayNickname: "alice|away")

		session.toggleAwayStatus(true, withComment: "Lunch")
		session.userNickname = "alice|away"
		session.toggleAwayStatus(true, withComment: "Meeting")
		session.toggleAwayStatus(false, withComment: nil)

		#expect(nicknameLines(session) == ["NICK alice|away", "NICK alice"])
		#expect(session.away.previousNickname == nil)
	}

	@Test("A reconnect says again that the user is away, and a connection they ask for does not", arguments: [
		SessionConnectMode.reconnect, .retry, .normal,
	])
	func awayIsSentAgainAfterAReconnect(mode: SessionConnectMode) {
		let session = session(awayNickname: "")
		session.toggleAwayStatus(true, withComment: "Lunch")
		session.away.resetForTeardown()
		session.sentLines.removeAllObjects()

		session.connectType = mode
		session.resendAwayAfterRegistration()

		let sent = session.sentLines.compactMap { $0 as? String }
		#expect(sent.contains { $0.hasPrefix("AWAY") } == (mode != .normal))
	}

	@Test("Coming back while disconnected is not undone by the reconnect")
	func comingBackWhileDisconnected() {
		let session = session(awayNickname: "alice|away")
		session.toggleAwayStatus(true, withComment: "Lunch")
		session.isLoggedIn = false

		session.toggleAwayStatus(false, withComment: nil)

		#expect(session.away.message == nil)
		#expect(session.away.previousNickname == nil)
	}

	@Test("Without an away nickname neither direction changes the nickname")
	func noAwayNicknameSendsNoNick() {
		let session = session(awayNickname: "")

		session.toggleAwayStatus(true, withComment: "Lunch")
		session.toggleAwayStatus(false, withComment: nil)

		#expect(nicknameLines(session).isEmpty)
	}

	@Test("Without an away nickname, one taken by hand while away survives coming back")
	func manualNicknameSurvivesComingBack() {
		let session = session(awayNickname: "")

		session.toggleAwayStatus(true, withComment: "Lunch")
		session.userNickname = "alice_"
		session.toggleAwayStatus(false, withComment: nil)

		#expect(nicknameLines(session).isEmpty)
		#expect(session.userNickname == "alice_")
	}

	/// A reconnect forgets what the away nickname stood in for.
	@Test("With nothing recorded, the away nickname gives way to the configured one")
	func unrecordedAwayNicknameReturnsToTheConfiguredOne() {
		let session = session(awayNickname: "alice|away")
		session.userNickname = "alice|away"

		session.toggleAwayStatus(false, withComment: nil)

		#expect(nicknameLines(session) == ["NICK alice"])
	}

	@Test("With nothing recorded, any other nickname is left alone")
	func unrecordedOtherNicknameStays() {
		let session = session(awayNickname: "alice|away")
		session.userNickname = "alice_"

		session.toggleAwayStatus(false, withComment: nil)

		#expect(nicknameLines(session).isEmpty)
	}
}
