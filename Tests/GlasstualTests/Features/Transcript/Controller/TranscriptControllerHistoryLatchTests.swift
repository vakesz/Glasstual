// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CoreData
@testable import Glasstual
import Testing

/// Holds the first history read open until the test lets it answer. Every read
/// after it returns an empty page, so a controller that starts a second one
/// finishes without help.
private actor FirstFetchGate {
	private var fetches = 0
	private var parked: CheckedContinuation<ScrollbackFetchOutcome, Never>?
	private var observers: [CheckedContinuation<Void, Never>] = []

	var fetchCount: Int {
		fetches
	}

	func fetch() async -> ScrollbackFetchOutcome {
		fetches += 1
		guard fetches == 1 else { return .page([]) }
		for observer in observers {
			observer.resume()
		}
		observers.removeAll()
		return await withCheckedContinuation { parked = $0 }
	}

	func waitUntilRequested() async {
		guard fetches == 0 else { return }
		await withCheckedContinuation { observers.append($0) }
	}

	func release() {
		parked?.resume(returning: .page([]))
		parked = nil
	}
}

@MainActor
@Suite("Controller history latch", .serialized)
struct TranscriptControllerHistoryLatchTests {
	private func window() -> MainWindow {
		MainWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
		           styleMask: .borderless, backing: .buffered, defer: false)
	}

	/** The flag that says "a reload is under way" is only cleared by the job
	 that finishes the replay. A job that never applies — because clearing the
	 view retired the generation it rendered for — has to leave the flag down
	 anyway, or the view refuses every later reload and parks its deferred
	 prepends for good. */
	@Test("A history job dropped mid-flight still leaves the view able to reload",
	      .timeLimit(.minutes(1)))
	func droppedHistoryJobDoesNotLatchTheReload() async {
		let session = ServerSession(config: ServerConfig())
		let window = window()
		let controller = TranscriptController(session: session, in: window, settings: AppServices.transcriptSettings)
		controller.loadsHistoryLazily = { false }
		controller.reloadsScrollbackOnLaunch = { true }
		defer { controller.tearDown(.permanentRemoval) }
		let gate = FirstFetchGate()
		controller.historyPageFetcher = { _ in await gate.fetch() }

		controller.ensureBackingView()
		await gate.waitUntilRequested()
		#expect(controller.historyRecovery.isReloading)

		/* Clearing retires the generation the parked read is rendering for, so
		 its output is dropped when it finally arrives. */
		controller.clear()
		await gate.release()
		await controller.drainRenderJobs()

		#expect(controller.historyRecovery.isReloading == false)
		#expect(controller.historyRecovery.isLoaded)
		#expect(await gate.fetchCount == 2)
	}

	/** The controller holds its session weakly, so a view can outlive the item
	 its lines belong to. A reload it cannot even submit must leave the flag
	 down: closing it would refuse every later reload for good. */
	@Test("A reload with nothing to attribute the lines to does not latch the flag")
	func reloadWithoutAnItemDoesNotLatchTheFlag() async throws {
		var session: ServerSession? = ServerSession(config: ServerConfig())
		let window = window()
		let controller = try TranscriptController(session: #require(session), in: window, settings: AppServices.transcriptSettings)
		controller.loadsHistoryLazily = { false }
		defer { controller.tearDown(.permanentRemoval) }
		controller.historyPageFetcher = { _ in .failed(.unavailable) }

		controller.ensureBackingView()
		await controller.drainRenderJobs()
		#expect(controller.historyRecovery.isLoaded == false)
		#expect(controller.historyRecovery.isReloading == false)

		weak let retiredSession = session
		session = nil
		try #require(retiredSession == nil)
		#expect(controller.associatedItem == nil)

		controller.notifyDidBecomeVisible()

		#expect(controller.historyRecovery.isReloading == false)
	}

	/** A retired view can no longer read history into a transcript, so Retry
	 has one job left: reopen the store. It has to do that whichever failure the
	 banner is showing — the one this view recorded, or the store's own. */
	@Test("Retry on a retired view repairs the store and clears the view's own failure")
	func retryAfterRetirementRepairsTheStore() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
			UUID().uuidString, isDirectory: true
		)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = ScrollbackStore(filenameSetting: ScrollbackFilenameFixture().store)
		let historySession = ScrollbackSession(
			store: store,
			databaseDirectory: { directory.path },
			reportFailure: { Issue.record("\($0)") }
		)
		let session = ServerSession(config: ServerConfig())
		let window = window()
		let controller = TranscriptController(
			session: session, in: window, inlineImageLoader: InlineImageLoader(),
			settings: AppServices.transcriptSettings,
			scrollback: Scrollback(session: historySession)
		)
		controller.historyPageFetcher = { _ in .page([]) }
		controller.historyRecovery.initialFailure = .unavailable
		#expect(controller.historyRecovery.localMessage != nil)
		#expect(controller.storageRecovery.localMessage == nil)

		controller.tearDown(.preservingRemoval)
		controller.retryHistory()
		#expect(controller.historyRecovery.isRetrying)
		await controller.historyRetryTask?.value

		#expect(controller.historyRecovery.isRetrying == false)
		#expect(controller.historyRecovery.initialFailure == nil)
		#expect(controller.historyRecovery.localMessage == nil)
		await historySession.prepareForTermination()
	}

	/// The banner offers Retry Server History only while both sides can ask
	/// for another page: the view has no request in flight and is not retired,
	/// and the session would admit a request for that channel before the oldest
	/// line the view shows. A view with no line has nothing to ask before, and
	/// a server console has no channel to ask about, so neither offers it.
	@Test("Retry Server History is offered only while the view can ask again")
	func serverHistoryRetryAvailability() async {
		let session = TestServerSession()
		session.enableCapability(.batch)
		session.enableCapability(.serverTime)
		session.enableCapability(.messageTags)
		session.enableCapability(.chatHistory)
		session.isLoggedIn = true
		let channel = Conversation(config: ConversationConfig(name: "#retry"))
		channel.associatedSession = session
		channel.activate()
		let window = window()
		let controller = TranscriptController(conversation: channel, in: window, settings: AppServices.transcriptSettings)
		defer { controller.tearDown(.permanentRemoval) }
		controller.historyPageFetcher = { _ in .page([]) }
		controller.loadsHistoryLazily = { false }
		controller.ensureBackingView()
		await controller.drainRenderJobs()
		#expect(controller.serverHistoryRetryIsAvailable == false)

		var line = ChatLine()
		line.messageBody = "oldest shown"
		line.lineType = .privateMessage
		line.nickname = "alice"
		controller.print(line)
		await controller.drainRenderJobs()
		#expect(controller.serverHistoryRetryIsAvailable)

		controller.serverHistory.request = ServerHistoryRequest(
			id: UUID(), before: Date(timeIntervalSince1970: 100), oldestLineNumber: "line"
		)
		#expect(controller.serverHistoryRetryIsAvailable == false)
		controller.serverHistory.request = nil
		#expect(controller.serverHistoryRetryIsAvailable)

		session.isLoggedIn = false
		#expect(controller.serverHistoryRetryIsAvailable == false)
		session.isLoggedIn = true

		let console = TranscriptController(session: session, in: window, settings: AppServices.transcriptSettings)
		defer { console.tearDown(.permanentRemoval) }
		#expect(console.serverHistoryRetryIsAvailable == false)

		controller.tearDown(.preservingRemoval)
		#expect(controller.serverHistoryRetryIsAvailable == false)
	}
}
