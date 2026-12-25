// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// A session goes away with its last owner, whatever its collaborators are
/// still waiting for.
@MainActor
@Suite("Session lifetime")
struct ServerSessionLifetimeTests {
	/** A collaborator is created on first use. Were the session's deinit to create
	 one, it would take a weak reference to a dying object, which ends the test
	 process rather than failing an expectation. */
	@Test("A session that never used a collaborator is released")
	func untouchedSessionIsReleased() {
		weak var released: ServerSession?

		do {
			let session = TestServerSession()
			released = session
			#expect(released != nil)
		}

		#expect(released == nil)
	}

	/** The session stays short of the welcome, because the recording window of a
	 test session keeps every session whose title it was asked to update. */
	@Test("A session waiting on metadata is released with its requests and timers")
	func pendingMetadataDoesNotKeepSession() throws {
		weak var released: ServerSession?
		weak var releasedMetadata: ProfileMetadata?
		weak var syncTimer: SessionTimer?

		do {
			let session = makeRegistrationSession()
			try session.negotiate("batch draft/metadata-2=before-connect")
			released = session
			releasedMetadata = session.metadata

			/* One set waits for its answer, one waits out a rate limit, and a
			 query and a postponed sync are outstanding. */
			var outcomes: [MetadataSetOutcome] = []
			session.metadata.setOwnValue("Ada", forKey: "display-name")
			session.metadata.setOwnValue("#112233", forKey: "color") { outcomes.append($0) }
			try session.receive(":irc.example.net FAIL METADATA RATE_LIMITED * color 60 :Slow down")
			session.metadata.clearOwnValues()
			try session.receive(":irc.example.net 774 ada #c 60")

			#expect(outcomes == [.rateLimited(retryAfter: 60)])
			#expect(session.metadata.queries.pending.count == 1)
			syncTimer = session.metadata.queries.syncRetries["#c"]?.timer
			#expect(syncTimer?.isActive == true)
		}

		#expect(released == nil)
		#expect(releasedMetadata == nil)
		#expect(syncTimer == nil)
	}

	/// The registration state holds the password, so it has to go with the session.
	@Test("A session waiting on a registration is released with it, and reports nothing")
	func pendingRegistrationDoesNotKeepSession() throws {
		weak var released: ServerSession?
		weak var releasedRegistration: AccountRegistrar?
		let log = AccountRegistrationEventLog()

		do {
			let session = makeRegistrationSession()
			released = session
			releasedRegistration = session.accountRegistration
			session.accountRegistration.register(
				AccountRegistrationRequest(account: .currentNickname, email: nil, password: "correct horse"),
				observer: log.observer
			)
			try session.negotiate("draft/account-registration=before-connect")
			#expect(session.accountRegistration.stage == .sent)
		}

		#expect(released == nil)
		#expect(releasedRegistration == nil)
		#expect(log.events == [.started])
	}

	@Test("A session waiting on history and a read marker is released with their timers")
	func pendingHistoryDoesNotKeepSession() throws {
		weak var released: ServerSession?
		weak var releasedHistory: ChatHistoryCoordinator?
		weak var releasedMarkers: ReadMarkerSync?
		weak var timeout: SessionTimer?

		do {
			let session = TestServerSession()
			session.isLoggedIn = true
			session.enableCapability([.batch, .serverTime, .messageTags, .labeledResponse, .chatHistory, .readMarker])
			let channel = try #require(session.findConversationOrCreate("#history"))
			released = session
			releasedHistory = session.chatHistory
			releasedMarkers = session.readMarkers

			let request = ServerHistoryRequest(id: UUID(), before: Date(timeIntervalSince1970: 100), oldestLineNumber: nil)
			#expect(session.chatHistory.requests.requestPage(request, in: channel))
			timeout = session.chatHistory.requests.request(for: channel.uniqueIdentifier)?.timeoutTimer
			#expect(timeout?.isActive == true)
			session.readMarkers.schedule(for: channel, date: Date(timeIntervalSince1970: 100))
			#expect(session.readMarkers.isSendScheduled)
		}

		#expect(released == nil)
		#expect(releasedHistory == nil)
		#expect(releasedMarkers == nil)
		#expect(timeout == nil)
	}
}
