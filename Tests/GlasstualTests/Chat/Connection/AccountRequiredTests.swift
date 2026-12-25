// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// A server that refuses a connection without an account: nothing reconnects by
/// itself, and the reader is asked once how to get one.
@MainActor
@Suite("Account required", .timeLimit(.minutes(1)))
struct AccountRequiredTests {
	private final class OpenedWindows {
		var windows: [AccountWindow] = []
	}

	private static let failure = ":irc.example.net FAIL * ACCOUNT_REQUIRED :You need an account"
	private static let error = ":irc.example.net ERROR :Closing Link"

	private func connectingSession() -> TestServerSession {
		let session = makeRegistrationSession()
		session.config.autoReconnect = true
		session.reconnect.isEnabled = true
		return session
	}

	private func untilAsked(_ session: TestServerSession) async throws {
		try await Eventually.until("the question") {
			session.recordedOutput.presentedAlerts.isEmpty == false && session.scheduled.confirmations.isEmpty
		}
	}

	@Test("A refusal ends reconnecting and asks once, when the connection has closed")
	func asksOnce() async throws {
		let session = connectingSession()
		defer { session.cancelReconnect() }

		try session.receive(Self.failure)
		try session.receive(Self.failure)
		try session.receive(Self.error)
		#expect(session.recordedOutput.presentedAlerts.isEmpty)
		session.connectionDidDisconnect(error: nil)
		try await untilAsked(session)

		let request = try #require(session.recordedOutput.presentedAlerts.first)
		#expect(session.recordedOutput.presentedAlerts.count == 1)
		#expect(session.reconnect.timer.isActive == false)
		#expect(session.reconnect.isEnabled == false)
		#expect(request.otherButton == nil)
		#expect(request.alternateButton != nil)
	}

	@Test("ERROR counts when the server said it requires an account, and not otherwise", arguments: [true, false])
	func errorBeforeWelcome(isAnnounced: Bool) throws {
		let session = connectingSession()
		defer { session.cancelReconnect() }
		if isAnnounced {
			try session.receive(":irc.example.net 005 ada ACCOUNTREQUIRED :are supported by this server")
		}
		try #require(session.supportInfo.requiresAccount == isAnnounced)

		try session.receive(Self.error)
		session.connectionDidDisconnect(error: nil)

		#expect(session.scheduled.confirmations.isEmpty != isAnnounced)
		#expect(session.reconnect.timer.isActive != isAnnounced)
	}

	@Test("A connection the server welcomed is not one it refused")
	func welcomeClears() throws {
		let session = connectingSession()
		defer { session.cancelReconnect() }

		try session.receive(Self.failure)
		try session.receive(":irc.example.net 001 ada :Welcome")
		try session.receive(Self.failure)
		session.connectionDidDisconnect(error: nil)

		#expect(session.scheduled.confirmations.isEmpty)
		#expect(session.reconnect.timer.isActive)
	}

	@Test("Each connection attempt may ask again")
	func nextAttemptAsksAgain() async throws {
		let session = connectingSession()

		for attempt in 1 ... 2 {
			session.setConnectionTransportForTesting(.connected)
			try session.receive(Self.failure)
			session.connectionDidDisconnect(error: nil)
			try await Eventually.until("question \(attempt)") {
				session.recordedOutput.presentedAlerts.count == attempt && session.scheduled.confirmations.isEmpty
			}
		}
	}

	@Test("Sign In opens the account settings, Create Account the registration, Cancel nothing", arguments: [
		(AlertResponse.default, [AccountWindow.signIn]), (.other, [.registration]), (.alternate, []),
	])
	func buttons(_ response: AlertResponse, windows: [AccountWindow]) async throws {
		let session = connectingSession()
		let opened = OpenedWindows()
		session.environment.services.openAccountWindow = { _, window in opened.windows.append(window) }
		session.recordedOutput.responseAnswer = response
		try session.negotiate("draft/account-registration=before-connect")

		try session.receive(Self.failure)
		session.connectionDidDisconnect(error: nil)
		try await untilAsked(session)

		#expect(session.recordedOutput.presentedAlerts.first?.otherButton != nil)
		#expect(opened.windows == windows)
	}

	@Test("A registration that only works after the welcome is not offered")
	func registrationAfterWelcomeIsNotOffered() async throws {
		let session = connectingSession()
		try session.negotiate("draft/account-registration")

		try session.receive(Self.failure)
		session.connectionDidDisconnect(error: nil)
		try await untilAsked(session)

		#expect(session.recordedOutput.presentedAlerts.first?.otherButton == nil)
	}

	@Test("A running registration hears of the refusal itself, and nothing reconnects")
	func runningRegistration() throws {
		let session = connectingSession()
		defer { session.cancelReconnect() }
		session.accountRegistration.register(
			AccountRegistrationRequest(account: .currentNickname, email: nil, password: "synthetic")
		) { _ in }
		try #require(session.isRegisteringAccount)

		try session.receive(Self.failure)
		session.connectionDidDisconnect(error: nil)

		#expect(session.scheduled.confirmations.isEmpty)
		#expect(session.reconnect.timer.isActive == false)
	}
}
