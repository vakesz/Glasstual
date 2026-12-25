// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/** "Wait for NickServ before joining" has to end somewhere.

 When the session writes the IDENTIFY line itself, the write starts a thirty
 second deadline. When the user only turns the setting on, for a bouncer that
 authenticates for them or a server that recognises their certificate, nothing
 writes it, and the wait has a longer deadline and warnings of its own. */
@MainActor
@Suite("Autojoin wait for identification")
struct ConnectionAutojoinWaitTests {
	private func waitingSession() -> TestServerSession {
		let session = TestServerSession(configDictionary: ["nickname": "mara", "autojoinWaitsForNickServ": true])
		session.markAsLoggedIn()
		session.startup.commands = .ready
		session.startup.requiresAuthentication = true

		return session
	}

	@Test("The wait arms both a warning and a deadline")
	func theWaitIsArmed() {
		let session = waitingSession()
		defer { session.stopAllTimers() }

		session.performAutoJoin()

		#expect(session.startup.authentication == .waiting(identificationSent: false))
		#expect(session.startup.authenticationTimer != nil)
		#expect(session.autojoin.delayedWarningTimer.isActive)
	}

	/// Every automatic join stops the warnings on its way in, because most of
	/// them are about to join. Re-entering the wait has to put them back.
	@Test("Re-entering the wait keeps the warnings running")
	func reenteringTheWaitKeepsTheWarningsRunning() {
		let session = waitingSession()
		defer { session.stopAllTimers() }

		session.performAutoJoin()
		session.performAutoJoin()

		#expect(session.autojoin.delayedWarningTimer.isActive)
		#expect(session.startup.authentication == .waiting(identificationSent: false))
	}

	@Test("The warning says what is being waited for, and stops after three")
	func theWarningPrintsAndIsBounded() {
		let session = waitingSession()
		defer { session.stopAllTimers() }
		session.performAutoJoin()

		for _ in 0 ..< 5 {
			session.onAutojoinDelayedWarningTimer()
		}

		#expect(session.autojoin.delayedWarningCount == AutojoinPolicy.maximumDelayedWarningCount)
		#expect(session.autojoin.delayedWarningTimer.isActive == false)

		let bodies = (session.printedLines as NSArray).compactMap {
			($0 as? [String: Any])?["messageBody"] as? String
		}

		#expect(bodies.contains(String(localized: .IRC.joiningChannelsHasBeenDelayedBecause)))
	}

	/// The user asked not to have the warnings, which is not the same as asking
	/// to wait for ever: the deadline still runs.
	@Test("Hidden warnings stop the printing, not the wait")
	func hiddenWarningsStillEndTheWait() {
		let session = waitingSession()
		defer { session.stopAllTimers() }
		session.config.hideAutojoinDelayedWarnings = true
		session.performAutoJoin()

		session.onAutojoinDelayedWarningTimer()

		#expect(session.autojoin.delayedWarningCount == 0)
		#expect(session.startup.authenticationTimer != nil)
	}

	@Test("Autojoin proceeds once the deadline expires")
	func autojoinProceedsAfterTheDeadline() throws {
		let session = waitingSession()
		defer { session.stopAllTimers() }
		let channel = try #require(session.findConversationOrCreate("#glasstual"))
		var channelConfig = channel.config
		channelConfig.autoJoin = true
		channel.updateConfig(channelConfig)
		session.performAutoJoin()

		#expect(session.isAutojoining == false)

		session.authenticationDeadlineExpired(for: session.startup.identifier)

		#expect(session.startup.authentication == .timedOut(identificationSent: false))
		#expect(session.startup.authentication.identificationIsOutstanding == false)
		#expect(session.startup.canJoin)
		#expect(session.isAutojoining || session.isAutojoined)
	}

	/// A connect command that identifies has the session waiting before the
	/// line is written, so the wait cannot tell from its own state that nothing
	/// will end it.
	@Test("An identification that is never reported as written still times out")
	func anUnwrittenIdentificationHasADeadline() {
		let session = waitingSession()
		defer { session.stopAllTimers() }
		session.noteIdentificationSent()

		session.performAutoJoin()

		#expect(session.startup.authentication == .waiting(identificationSent: true))
		#expect(session.startup.authenticationTimer?.isActive == true)

		session.authenticationDeadlineExpired(for: session.startup.identifier)

		#expect(session.startup.canJoin)
	}

	@Test("Services that ask during the wait are answered once", arguments: [false, true])
	func aRequestDuringTheWaitIsAnsweredOnce(_ timedOut: Bool) throws {
		let session = TestServerSession(
			configDictionary: ["nickname": "mara", "autojoinWaitsForNickServ": true],
			nicknamePassword: "secret"
		)
		defer { session.stopAllTimers() }
		session.userNickname = "mara"
		session.markAsLoggedIn()
		session.forwardsProcessedMessages = true
		session.startup.commands = .ready
		session.startup.requiresAuthentication = true
		session.performAutoJoin()
		if timedOut {
			session.authenticationDeadlineExpired(for: session.startup.identifier)
		}
		let request = ":NickServ!NickServ@services. NOTICE mara :This nickname is registered. "
			+ "Please choose a different nickname, or identify via /msg NickServ IDENTIFY mara <password>"

		for _ in 0 ..< 2 {
			try session.processIncomingMessage(#require(Message(line: request, on: session)))
		}

		let identifications = session.sentLines.compactMap { $0 as? String }.filter { $0.contains("IDENTIFY secret") }
		#expect(identifications.count == 1)
		#expect(session.startup.canJoin == timedOut)
	}

	/// The deadline belongs to one connection attempt. A reconnect replaces the
	/// coordinator, and the old attempt's expiry must not join for the new one.
	@Test("A deadline from a previous attempt is ignored")
	func aStaleDeadlineIsIgnored() {
		let session = waitingSession()
		defer { session.stopAllTimers() }
		session.performAutoJoin()
		let staleIdentifier = session.startup.identifier
		session.cancelConnectCommandSettling()

		session.authenticationDeadlineExpired(for: staleIdentifier)

		#expect(session.startup.authentication == .pending)
	}

	/** Identification that really is under way already has its own, shorter
	 deadline. Re-entering the wait turns the warnings back on and leaves that
	 deadline where it is, rather than restarting the clock on every automatic
	 join and pushing the answer further away each time. */
	@Test("A pending identification write keeps its own deadline")
	func aPendingIdentificationKeepsItsDeadline() throws {
		let session = waitingSession()
		defer { session.stopAllTimers() }

		session.noteNickServIdentificationWritten()

		#expect(session.startup.authentication == .waiting(identificationSent: true))
		let deadline = try #require(session.startup.authenticationTimer)

		session.performAutoJoin()

		#expect(session.startup.authenticationTimer === deadline)
		#expect(deadline.isActive)
		#expect(session.startup.authentication == .waiting(identificationSent: true))
		#expect(session.autojoin.delayedWarningTimer.isActive)
	}
}
