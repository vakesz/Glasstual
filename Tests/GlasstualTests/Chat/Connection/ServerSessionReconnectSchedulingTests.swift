// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/** The ping and pong schedule is covered by `ConnectionTimerPolicy`;
 what happens after the connection has actually dropped is this timer. Two
 things go wrong silently here: a session that schedules nothing never comes
 back, and a session that restarts an already-pending run reconnects in a tight
 loop rather than every twenty seconds.

 A sleep-mode disconnect is a separate switch: the user who turned off
 "disconnect on sleep" expects to be reconnected on wake even when automatic
 reconnection is otherwise off. */
@MainActor
@Suite("Reconnect scheduling")
struct ServerSessionReconnectSchedulingTests {
	private func session(autoReconnect: Bool, autoSleepModeDisconnect: Bool = true) -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "mara", "username": "mara"])
		session.config.autoReconnect = autoReconnect
		session.config.autoSleepModeDisconnect = autoSleepModeDisconnect

		return session
	}

	@Test("Automatic reconnection off schedules nothing")
	func reconnectionOffSchedulesNothing() {
		let session = session(autoReconnect: false)

		session.startReconnectTimer()

		#expect(session.reconnect.timer.isActive == false)
	}

	@Test("Automatic reconnection on schedules a repeating run")
	func reconnectionOnSchedulesARepeatingRun() {
		let session = session(autoReconnect: true)
		defer { session.stopReconnectTimer() }

		session.startReconnectTimer()

		#expect(session.reconnect.timer.isActive)
	}

	/// A second drop while a reconnect is already pending must not restart the
	/// countdown, or the interval collapses towards zero.
	/** A fixed twenty seconds forever is a session that knocks at the same rate
	 whether the server bounced once or has been down since yesterday, and an
	 outage has every session on the network knock in lockstep. The delay doubles
	 to a five-minute ceiling, and the jitter takes up to a quarter back off so
	 the attempts spread out instead of arriving together. */
	@Test("The delay doubles up to the ceiling")
	func theDelayBacksOff() {
		let delay = { (attempt: UInt) in
			ConnectionTimerPolicy.reconnectDelay(attempt: attempt, jitter: 0)
		}

		#expect(delay(0) == ConnectionTimerPolicy.reconnectInterval)
		#expect(delay(1) == 40)
		#expect(delay(2) == 80)
		#expect(delay(3) == 160)
		#expect(delay(4) == ConnectionTimerPolicy.maximumReconnectInterval)
		#expect(delay(50) == ConnectionTimerPolicy.maximumReconnectInterval)
	}

	nonisolated static let jitterCases: [(attempt: UInt, jitter: Double)] = (UInt(0) ... 8).flatMap { attempt in
		[0.0, 0.25, 0.5, 1.0, -3.0, 7.0].map { (attempt: attempt, jitter: $0) }
	}

	@Test("Jitter shortens the delay by at most a quarter, and never past zero", arguments: Self.jitterCases)
	func jitterIsBounded(_ attempt: UInt, _ jitter: Double) {
		let full = ConnectionTimerPolicy.reconnectDelay(attempt: attempt, jitter: 0)
		let delay = ConnectionTimerPolicy.reconnectDelay(attempt: attempt, jitter: jitter)

		#expect(delay > 0)
		#expect(delay <= full)
		#expect(delay >= full * 0.75)
	}

	/// Each scheduled attempt has to wait longer than the last, or the backoff
	/// is a number nothing reads.
	@Test("Each scheduled run waits longer than the one before it")
	func consecutiveRunsGrow() {
		let session = session(autoReconnect: true)
		defer { session.stopReconnectTimer() }

		session.startReconnectTimer()
		let first = session.reconnect.timer.interval
		session.stopReconnectTimer()
		session.startReconnectTimer()
		let second = session.reconnect.timer.interval

		#expect(second > first)
		#expect(session.reconnect.attemptCount == 2)
	}

	/// A server that sends 001 and then drops the connection has not shown the
	/// endpoint is usable, so the next attempt keeps backing off.
	@Test("A registration that drops quickly keeps the backoff")
	func shortLivedRegistrationKeepsTheBackoff() {
		let session = session(autoReconnect: true)
		defer { session.cancelReconnect() }
		session.setConnectionTransportForTesting(.connected)
		session.reconnect.isEnabled = true
		session.reconnect.attemptCount = 3
		session.markAsLoggedIn()

		session.changeStateOff()

		let expected = ConnectionTimerPolicy.reconnectDelay(attempt: 3, jitter: 0)

		#expect(session.reconnect.attemptCount == 4)
		// The jitter is drawn at random, so the delay is a range, not a number.
		#expect(session.reconnect.timer.interval <= expected)
		#expect(session.reconnect.timer.interval >= expected * 0.75)
	}

	@Test("A registration that holds clears the backoff")
	func stableRegistrationClearsTheBackoff() {
		let session = session(autoReconnect: true)
		defer { session.cancelReconnect() }
		session.setConnectionTransportForTesting(.connected)
		session.reconnect.isEnabled = true
		session.reconnect.attemptCount = 3
		session.markAsLoggedIn()
		session.reconnect.registeredAt = ProcessInfo.processInfo.systemUptime
			- ConnectionTimerPolicy.stableRegistrationInterval

		session.changeStateOff()

		let first = ConnectionTimerPolicy.reconnectInterval

		#expect(session.reconnect.attemptCount == 1)
		#expect(session.reconnect.timer.interval <= first)
		#expect(session.reconnect.timer.interval >= first * 0.75)
	}

	@Test("A pending run is left alone rather than restarted")
	func aPendingRunIsNotRestarted() {
		let session = session(autoReconnect: true)
		defer { session.stopReconnectTimer() }

		session.startReconnectTimer()
		let scheduled = session.reconnect.timer
		session.startReconnectTimer()

		#expect(session.reconnect.timer === scheduled)
		#expect(session.reconnect.timer.isActive)
	}

	@Test("Stopping clears the pending run, and stopping twice is harmless")
	func stoppingClearsThePendingRun() {
		let session = session(autoReconnect: true)

		session.startReconnectTimer()
		session.stopReconnectTimer()
		session.stopReconnectTimer()

		#expect(session.reconnect.timer.isActive == false)
	}

	/** After a sleep-mode disconnect the switch that decides is
	 `autoSleepModeDisconnect`, inverted: the user who asked not to be
	 disconnected on sleep is the one who wants reconnecting on wake, whatever
	 the general reconnection setting says. */
	@Test("A sleep-mode drop follows the disconnect-on-sleep setting instead")
	func sleepModeUsesTheSleepSetting() {
		let reconnecting = session(autoReconnect: false, autoSleepModeDisconnect: false)
		defer { reconnecting.stopReconnectTimer() }
		reconnecting.reconnect.isEnabledForSleepMode = true

		reconnecting.startReconnectTimer()

		#expect(reconnecting.reconnect.timer.isActive)

		let quiet = session(autoReconnect: true, autoSleepModeDisconnect: true)
		defer { quiet.stopReconnectTimer() }
		quiet.reconnect.isEnabledForSleepMode = true

		quiet.startReconnectTimer()

		#expect(quiet.reconnect.timer.isActive == false)
	}

	/// The run fires on a schedule, so it has to answer for a session that
	/// reconnected in the meantime by doing nothing at all.
	@Test("The scheduled run does nothing while the session is already connected")
	func theRunIsANoOperationWhileConnected() {
		let session = session(autoReconnect: true)
		session.setConnectionTransportForTesting(.connected)

		session.onReconnectTimer()

		#expect(session.isConnecting == false)
		#expect(session.sentLines.count == 0)
	}

	@Test("A refused reconnect retains the intent established by disconnect teardown")
	func refusedAttemptRearmsAfterTeardown() throws {
		let session = session(autoReconnect: true)
		defer { session.cancelReconnect() }
		session.config.serverList = []
		session.setConnectionTransportForTesting(.connected)
		session.reconnect.isEnabled = true

		session.changeStateOff()
		try #require(session.reconnect.timer.isActive)
		let firstDelay = session.reconnect.timer.interval

		// A one-shot timer stops itself before invoking its action.
		session.stopReconnectTimer()
		session.onReconnectTimer()

		#expect(!session.isConnecting)
		#expect(session.reconnect.isEnabled)
		#expect(session.reconnect.timer.isActive)
		#expect(session.reconnect.timer.interval > firstDelay)
		#expect(session.reconnect.attemptCount == 2)
	}

	@Test("Cancelling after teardown prevents a queued reconnect callback from restarting the schedule")
	func cancellationEndsReconnectIntent() {
		let session = session(autoReconnect: true)
		session.setConnectionTransportForTesting(.connected)
		session.reconnect.isEnabled = true
		session.changeStateOff()

		session.cancelReconnect()
		session.onReconnectTimer()

		#expect(!session.reconnect.isEnabled)
		#expect(!session.reconnect.timer.isActive)
		#expect(!session.isConnecting)
	}

	// MARK: - Server redirects

	/// A session on `origin.invalid:6667` that has not registered yet.
	private func registeringSession(autoReconnect: Bool) -> TestServerSession {
		let session = session(autoReconnect: autoReconnect)
		session.forwardsProcessedMessages = true
		session.config.serverList = [ServerEndpoint(serverAddress: "origin.invalid", serverPort: 6667)]
		attachSocket(to: session, host: "origin.invalid", port: 6667)
		return session
	}

	private func attachSocket(to session: TestServerSession, host: String, port: UInt16) {
		var config = ConnectionConfig()
		config.serverAddress = host
		config.serverPort = port
		session.socket = Connection(config: config, onSession: session)
		session.setConnectionTransportForTesting(.connected)
	}

	@Test("A redirect waits for the reconnect delay, whatever the reconnect setting", arguments: [true, false])
	func redirectArmsTheTimer(_ autoReconnect: Bool) {
		let session = registeringSession(autoReconnect: autoReconnect)
		defer { session.cancelReconnect() }

		session.connectionDidReceive(":server 010 me other.invalid 6668 :Try another server")
		#expect(session.isConnected == false)

		#expect(session.isConnecting == false)
		#expect(session.reconnect.timer.isActive)
		#expect(session.reconnect.isEnabled)
		#expect(session.endpoints.pending?.host == "other.invalid")
	}

	@Test("A redirect to the server it came from is not followed")
	func redirectToTheSameServerIsRefused() {
		let session = registeringSession(autoReconnect: false)

		session.connectionDidReceive(":server 010 me ORIGIN.invalid 6667 :Try another server")
		#expect(session.isConnected == false)

		#expect(session.endpoints.pending == nil)
		#expect(session.reconnect.timer.isActive == false)
	}

	@Test("A second redirect in one connection attempt is not followed")
	func secondRedirectIsRefused() throws {
		let session = registeringSession(autoReconnect: false)
		session.connectionDidReceive(":server 010 me other.invalid 6668 :Try another server")
		session.stopReconnectTimer()
		let endpoint = try #require(session.takeConnectionEndpoint())
		attachSocket(to: session, host: endpoint.serverAddress, port: endpoint.serverPort)

		session.connectionDidReceive(":server 010 me origin.invalid 6667 :Try another server")
		#expect(session.isConnected == false)

		#expect(session.endpoints.pending == nil)
		#expect(session.reconnect.timer.isActive == false)
	}

	@Test("Cancelling a waiting redirect forgets where it pointed")
	func cancellingForgetsTheRedirect() {
		let session = registeringSession(autoReconnect: true)
		session.connectionDidReceive(":server 010 me other.invalid 6668 :Try another server")

		session.cancelReconnect()

		#expect(session.endpoints.pending == nil)
		#expect(session.reconnect.timer.isActive == false)
	}

	@Test("A disconnect with automatic reconnection disabled ends the reconnect intent")
	func disabledPolicyEndsReconnectIntent() {
		let session = session(autoReconnect: false)
		session.setConnectionTransportForTesting(.connected)
		session.reconnect.isEnabled = true
		session.reconnect.attemptCount = 3

		session.changeStateOff()

		#expect(!session.reconnect.isEnabled)
		#expect(!session.reconnect.timer.isActive)
		#expect(session.reconnect.attemptCount == 0)
	}
}
