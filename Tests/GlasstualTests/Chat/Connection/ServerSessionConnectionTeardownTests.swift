// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What a connection leaves behind when it ends, and in which order the parts
/// of the session report it.
@MainActor
@Suite("Connection teardown", .timeLimit(.minutes(1)))
struct ServerSessionConnectionTeardownTests {
	private enum Report: Equatable {
		case historyCancelled
		case registrationFailed
		case profilesReset
		case capabilitiesChanged
	}

	/// Writes down what the session reports, in the order it reports it.
	private final class ReportLog: ServerHistoryPresenting {
		private(set) var reports: [Report] = []
		private let subscriptions = NotificationSubscriptions()

		func observe(_ session: ServerSession) {
			subscriptions.observe(SessionProfilesDidChange.self, of: session) { [weak self] message in
				if message.isReset {
					self?.reports.append(.profilesReset)
				}
			}
			subscriptions.observe(SessionCapabilitiesDidChange.self, of: session) { [weak self] _ in
				self?.reports.append(.capabilitiesChanged)
			}
		}

		func receiveServerHistory(_ outcome: ServerHistoryOutcome, for _: ServerHistoryRequest) {
			if case .cancelled = outcome {
				reports.append(.historyCancelled)
			}
		}

		func noteRegistration(_ event: AccountRegistrationEvent) {
			if event == .failed(.disconnected, serverMessage: nil) {
				reports.append(.registrationFailed)
			}
		}
	}

	/// A session in `#c` with its questions going to `router`.
	private func makeSession(router: PromptRouter) throws -> TestServerSession {
		let session = try makeMetadataSession(
			offer: "batch draft/metadata-2 draft/chathistory draft/read-marker draft/account-registration message-tags server-time"
		)
		session.environment.settings.requestChatHistory = true
		session.environment.settings.synchronizeReadMarkers = true
		router.style = { .conversation }
		router.resolveAnchor = { $0.conversationID ?? $0.sessionID }
		session.environment.services.prompts = router
		return session
	}

	@Test("Every part of the session forgets the connection, in the order it always has")
	func teardown() async throws {
		let router = PromptRouter(registry: PendingPromptRegistry())
		let session = try makeSession(router: router)
		let channel = try #require(session.findConversation("#c"))
		try session.receive(":irc.example.net METADATA ada display-name * :Ada")
		try session.receive(":irc.example.net METADATA #c display-name * :Channel")

		/* A question of the connection's own, and a transfer waiting on the user. */
		var scope = session.promptScope()
		scope.connection = PromptConnection(startupIdentifier: session.startup.identifier, socketIdentifier: nil)
		let consent = ServerSession.credentialConsentAlert(host: "irc.example.net")
		let question = Task { await router.ask(consent, about: scope) }
		let certificate = try #require(DCCPeerCertificate(der: PeerCertificateFixture.ellipticCurve()))
		let transfer = Task {
			await session.directConnections.questions.decide(about: certificate, context: DCCPeerContext(
				nickname: { "peer" }, isCurrent: { true }, awaitingDecision: { _ in }
			))
		}
		try await Eventually.until("both questions") { router.registry.pending.count == 2 }

		session.xdcc.perform(CommandArguments("send peer #5"), command: "XDCC", targetConversation: nil)
		#expect(session.xdcc.requests.isEmpty == false)

		let log = ReportLog()
		let history = ServerHistoryRequest(id: UUID(), before: Date(timeIntervalSince1970: 1_700_000_000), oldestLineNumber: nil)
		#expect(session.chatHistory.requests.requestPage(history, in: channel, presentation: log))
		session.accountRegistration.register(
			AccountRegistrationRequest(account: .currentNickname, email: nil, password: "correct horse"),
			observer: log.noteRegistration
		)
		#expect(session.accountRegistration.stage.isIdle == false)

		let timers = [
			session.autojoin.timer, session.autojoin.delayedWarningTimer,
			session.liveness.pongTimer, session.retryTimer,
		]
		for timer in timers {
			timer.start(600)
		}
		session.config.usesSASL = true
		session.config.pendingNicknamePassword = .set("correct horse")
		#expect(session.sasl.selectMechanism(fromOffered: ["PLAIN"]))
		#expect(session.sasl.startExchange())
		#expect(session.sasl.isDeadlineRunning)
		session.presence.updateTracking()
		session.presence.who.startPolling()
		#expect(session.presence.isPolling)
		#expect(session.presence.who.isPolling)
		session.readMarkers.schedule(for: channel, date: Date(timeIntervalSince1970: 1_700_000_000))
		#expect(session.readMarkers.isSendScheduled)
		log.observe(session)

		session.changeStateOff()

		#expect(await question.value.response == consent.escapeButton)
		#expect(await transfer.value == false)
		#expect(router.registry.pending.isEmpty)
		#expect(session.xdcc.requests.isEmpty)
		#expect(timers.allSatisfy { $0.isActive == false })
		#expect(session.sasl.isDeadlineRunning == false)
		#expect(session.sasl.exchange == nil)
		#expect(session.presence.isPolling == false)
		#expect(session.presence.who.isPolling == false)
		#expect(session.readMarkers.isSendScheduled == false)
		#expect(session.readMarkers.pendingDates.isEmpty)

		#expect(log.reports.filter { $0 != .capabilitiesChanged } == [.historyCancelled, .registrationFailed, .profilesReset])
		#expect(log.reports.last == .capabilitiesChanged)

		#expect(session.isConnected == false)
		#expect(session.isLoggedIn == false)
		#expect(session.capabilities.isEmpty)
		#expect(session.enabledCapabilityNames.isEmpty)
		#expect(session.accountRegistration.stage.isIdle)
		#expect(session.metadata.ownWireValues.isEmpty)
		#expect(session.metadata.ownProfileLoaded == false)
		#expect(session.metadata.requestedSubscription.isEmpty)
		#expect(channel.channelProfile.isEmpty)
		#expect(channel.isActive == false)
		#expect(session.userList.isEmpty)
	}
}
