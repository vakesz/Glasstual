// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Synchronization
import Testing

@MainActor
struct CertificateTrustRequestTests {
	private final class Presenter {
		var decision: ((Bool) -> Void)?
		var presentations = 0
		var dismissals = 0

		func present(_: SecureConnectionInformation, decided: @escaping (Bool) -> Void) -> (() -> Void)? {
			presentations += 1
			decision = decided
			return { self.dismissals += 1 }
		}
	}

	@Test("Cancellation before export refuses once and ignores the late certificate")
	func cancelBeforePresentation() {
		let presenter = Presenter()
		var decisions: [Bool] = []
		let request = CertificateTrustRequest(present: presenter.present) { decisions.append($0) }
		request.cancel()
		request.present(.none)
		request.cancel()
		#expect(decisions == [false])
		#expect(presenter.presentations == 0)
		#expect(presenter.dismissals == 0)
	}

	@Test("Cancellation dismisses only its own panel and ignores a late approval")
	func cancelVisiblePresentation() {
		let firstPresenter = Presenter()
		let secondPresenter = Presenter()
		var decisions: [Bool] = []
		let first = CertificateTrustRequest(present: firstPresenter.present) { decisions.append($0) }
		let second = CertificateTrustRequest(present: secondPresenter.present, decided: { _ in })
		first.present(.none)
		second.present(.none)
		first.cancel()
		firstPresenter.decision?(true)
		#expect(decisions == [false])
		#expect(firstPresenter.dismissals == 1)
		#expect(secondPresenter.dismissals == 0)
		second.cancel()
	}

	@Test("A user decision completes once", arguments: [false, true])
	func completesOnce(trusted: Bool) {
		let presenter = Presenter()
		var decisions: [Bool] = []
		let request = CertificateTrustRequest(present: presenter.present) { decisions.append($0) }
		request.present(.none)
		request.present(.none)
		presenter.decision?(trusted)
		presenter.decision?(!trusted)
		request.cancel()
		#expect(decisions == [trusted])
		#expect(presenter.presentations == 1)
		#expect(presenter.dismissals == 1)
	}

	@Test("An unavailable presenter refuses trust")
	func presentationFailure() {
		var decisions: [Bool] = []
		let request = CertificateTrustRequest(present: { _, _ in nil }, decided: { decisions.append($0) })
		request.present(.none)
		request.cancel()
		#expect(decisions == [false])
	}

	@Test("A synchronous decision dismisses the returned panel without answering twice")
	func synchronousDecision() {
		var decisions: [Bool] = []
		var dismissals = 0
		let request = CertificateTrustRequest(present: { _, decide in
			decide(true)
			return { dismissals += 1 }
		}, decided: { decisions.append($0) })
		request.present(.none)
		#expect(decisions == [true])
		#expect(dismissals == 1)
	}

	@Test("Releasing an unanswered request dismisses it and refuses trust")
	func releaseUnansweredRequest() {
		let presenter = Presenter()
		var decisions: [Bool] = []
		var request: CertificateTrustRequest? = CertificateTrustRequest(present: presenter.present) { decisions.append($0) }
		request?.present(.none)
		request = nil
		#expect(decisions == [false])
		#expect(presenter.dismissals == 1)
		presenter.decision?(true)
		#expect(decisions == [false])
	}

	@Test("An unrelated connection cannot cancel the application's pending certificate prompt")
	func unrelatedConnectionClose() {
		let panel = CertificatePresenter(prompts: RecordingSessionOutput())
		var decisions: [Bool] = []
		let pending = panel.beginTrustRequest(retention: .remembered) { decisions.append($0) }
		let session = ServerSession(config: ServerConfig(), environment: ChatEnvironment(
			settings: .current(), services: ChatServices(certificates: panel)
		))
		let connection = Connection(config: ConnectionConfig(), onSession: session)
		connection.close()
		#expect(decisions.isEmpty)
		pending.cancel()
		#expect(decisions == [false])
	}

	/// The export of nothing cannot be shown, so a request that gets its turn
	/// with one refuses at once: the refusals show the order.
	@Test("Certificate questions are asked in the order they came, one at a time")
	func questionsWaitTheirTurn() {
		let panel = CertificatePresenter(prompts: RecordingSessionOutput())
		var refused: [Int] = []
		let first = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(1) }
		let second = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(2) }
		let third = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(3) }
		third.present(.none)
		second.present(.none)
		#expect(refused.isEmpty, "the first is still being asked")

		first.cancel()

		#expect(refused == [1, 2, 3])
	}

	@Test("A question that is cancelled while it waits is skipped")
	func cancelledQuestionLeavesTheQueue() {
		let panel = CertificatePresenter(prompts: RecordingSessionOutput())
		var refused: [Int] = []
		let first = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(1) }
		let second = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(2) }
		let third = panel.beginTrustRequest(retention: .remembered) { _ in refused.append(3) }
		third.present(.none)

		second.cancel()
		#expect(refused == [2])

		first.cancel()
		#expect(refused == [2, 1, 3])
	}

	@Test("The panel says what continuing stores")
	func panelSaysWhatContinuingStores() {
		let once = CertificatePresenter.trustPromptBody(serverName: "irc.example.test", retention: .connectionOnly)
		let remembered = CertificatePresenter.trustPromptBody(serverName: "irc.example.test", retention: .remembered)
		let replaced = CertificatePresenter.trustPromptBody(serverName: "irc.example.test", retention: .replacesRemembered)

		#expect(once.contains("irc.example.test"))
		#expect(remembered == once + "\n\n" + String(localized: .ServerApprovals.certificateIsRemembered))
		#expect(replaced == once + "\n\n" + String(localized: .ServerApprovals.certificateReplacesRemembered))
	}

	@Test("A missing XPC connection refuses trust and releases the prompt reservation")
	func missingConnection() {
		let presenter = CertificatePresenter(prompts: RecordingSessionOutput())
		let session = ServerSession(config: ServerConfig(), environment: ChatEnvironment(
			settings: .current(), services: ChatServices(certificates: presenter)
		))
		let connection = Connection(config: ConnectionConfig(), onSession: session)
		session.socket = connection
		defer { session.socket = nil }
		let decisions = Mutex<[Bool]>([])
		connection.requestCertificateTrust { trusted in decisions.withLock { $0.append(trusted) } }
		#expect(decisions.withLock { $0 } == [false])
		#expect(connection.certificateTrustRequest == nil)
		expectFreeTurn(presenter)
	}

	/// A request with nothing ahead of it is presented, and refused, at once.
	private func expectFreeTurn(_ presenter: CertificatePresenter) {
		var decisions: [Bool] = []
		let next = presenter.beginTrustRequest(retention: .remembered) { decisions.append($0) }
		next.present(.none)
		#expect(decisions == [false])
	}

	@Test("Malformed certificate data releases the application's prompt reservation")
	func malformedCertificate() {
		let panel = CertificatePresenter(prompts: RecordingSessionOutput())
		var decisions: [Bool] = []
		let pending = panel.beginTrustRequest(retention: .remembered) { decisions.append($0) }
		pending.present(.none)
		#expect(decisions == [false])
		expectFreeTurn(panel)
	}

	@Test("Shutdown and strict TLS refuse certificate overrides before requesting a prompt", arguments: [false, true])
	func refusesOverridesWhenProhibited(applicationIsTerminating: Bool) {
		let application = RecordingApplicationState()
		application.applicationIsTerminating = applicationIsTerminating
		let panel = CertificatePresenter(prompts: RecordingSessionOutput())
		let session = ServerSession(config: ServerConfig(), environment: ChatEnvironment(
			settings: .current(), services: ChatServices(applicationState: application, certificates: panel)
		))
		var config = ConnectionConfig()
		config.connectionRequiresTrustedCertificate = !applicationIsTerminating
		let connection = Connection(config: config, onSession: session)
		session.socket = connection
		defer { session.socket = nil }
		let decisions = Mutex<[Bool]>([])

		connection.requestCertificateTrust { trusted in decisions.withLock { $0.append(trusted) } }

		#expect(decisions.withLock { $0 } == [false])
		#expect(connection.certificateTrustRequest == nil)
	}
}
