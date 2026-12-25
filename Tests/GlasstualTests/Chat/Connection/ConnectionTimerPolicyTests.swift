// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// The intervals and decisions behind the ping, retry and reachability timers.
@MainActor
struct ConnectionTimerPolicyTests {
	struct PongCase: Sendable {
		let elapsed: TimeInterval
		let eof: Bool
		let disconnect: Bool
		let ping: Bool
		let warned: Bool
		let action: String
	}

	nonisolated static let pongCases: [PongCase] = [
		PongCase(elapsed: 0, eof: false, disconnect: false, ping: true, warned: false, action: "none"),
		PongCase(elapsed: 269, eof: false, disconnect: false, ping: true, warned: false, action: "none"),
		PongCase(elapsed: 270, eof: false, disconnect: false, ping: true, warned: false, action: "ping"),
		PongCase(elapsed: 270, eof: false, disconnect: false, ping: false, warned: false, action: "none"),
		PongCase(elapsed: 359, eof: false, disconnect: false, ping: true, warned: false, action: "ping"),
		PongCase(elapsed: 360, eof: false, disconnect: false, ping: true, warned: false, action: "warnTimeout"),
		PongCase(elapsed: 360, eof: false, disconnect: false, ping: true, warned: true, action: "none"),
		PongCase(elapsed: 360, eof: false, disconnect: true, ping: true, warned: false, action: "disconnect"),
		PongCase(elapsed: 360, eof: false, disconnect: true, ping: true, warned: true, action: "disconnect"),
		PongCase(elapsed: 360, eof: true, disconnect: false, ping: true, warned: true, action: "disconnect"),
		// With pinging off the server was never asked to speak, so silence means nothing.
		PongCase(elapsed: 360, eof: false, disconnect: true, ping: false, warned: false, action: "none"),
		PongCase(elapsed: 360, eof: true, disconnect: true, ping: false, warned: false, action: "disconnect"),
	]

	@Test("Silence escalates from a ping to a warning to a disconnect", arguments: Self.pongCases)
	func pongAction(_ testCase: PongCase) {
		#expect(
			ConnectionTimerPolicy.pongAction(
				elapsed: testCase.elapsed,
				eofReceived: testCase.eof,
				disconnectOnTimeout: testCase.disconnect,
				pingEnabled: testCase.ping,
				warningAlreadyShown: testCase.warned
			).description == testCase.action
		)
	}

	// MARK: - Reachability

	private func session(disconnectsOnChange: Bool, loggedIn: Bool) -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "mara", "username": "mara"])

		session.config.performDisconnectOnReachabilityChange = disconnectsOnChange

		if loggedIn {
			session.markAsLoggedIn()
		}

		return session
	}

	@Test("Regaining the network leaves the session alone")
	func reachableDoesNothing() {
		let session = session(disconnectsOnChange: true, loggedIn: true)

		session.noteReachabilityChanged(true)

		#expect(session.disconnectType == .normal)
		#expect(session.reconnect.isEnabled == false)
	}

	@Test("Losing the network acts only on a logged-in session that asked for it", arguments: [
		(true, true, true),
		(true, false, false),
		(false, true, false),
		(false, false, false),
	])
	func lossActsOnlyWhenAskedFor(_ setting: Bool, _ loggedIn: Bool, _ acts: Bool) {
		let session = session(disconnectsOnChange: setting, loggedIn: loggedIn)

		session.noteReachabilityChanged(false)

		#expect((session.disconnectType == .reachabilityChange) == acts)
		#expect(session.reconnect.isEnabled == acts)
	}
}

private extension ConnectionTimerPolicy.PongAction {
	var description: String {
		switch self {
		case .none: "none"
		case .ping: "ping"
		case .warnTimeout: "warnTimeout"
		case .disconnect: "disconnect"
		}
	}
}
