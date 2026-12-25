// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// Pages of history a server sends, as the controller asks for them and puts them above the transcript.
@MainActor
@Suite("Controller server history", .serialized)
struct TranscriptControllerServerHistoryTests: TranscriptControllerFixture {
	@Test(
		"Empty wire history pages complete; only labeled pages prove exhaustion",
		arguments: [false, true],
		[false, true]
	)
	func emptyServerPageCompletes(labeled: Bool, nested: Bool) async throws {
		try await withServerHistoryController(labeled: labeled) { session, channel, controller in
			_ = try #require(session.socket)
			let request = try #require(controller.history.server.handshake.request)
			let label = try outgoingHistoryLabel(on: session)
			let tags = label.map { "@label=\($0) " } ?? ""
			if nested {
				session.connectionDidReceive("\(tags)BATCH +wrapper labeled-response")
				session.connectionDidReceive("@batch=wrapper BATCH +page chathistory \(channel.name)")
				session.connectionDidReceive("BATCH -page")
				#expect(controller.history.server.handshake.request == request)
				session.connectionDidReceive("BATCH -wrapper")
			} else {
				session.connectionDidReceive("\(tags)BATCH +page chathistory \(channel.name)")
				session.connectionDidReceive("BATCH -page")
			}
			#expect(controller.history.server.handshake.request == nil)
			#expect(controller.history.server.handshake.exhaustedBefore == (labeled ? request.before : nil))
			#expect(!controller.history.server.handshake.failed)
			#expect(session.chatHistory.requests.isEmpty)
			let count = session.sentLines.count
			controller.history.loadOlder()
			await controller.drainRenderJobs()
			#expect(
				session.sentLines.count == count,
				"An empty or duplicate-only response must not create a scroll-triggered request loop"
			)
			controller.history.server.retry()
			#expect(controller.history.server.handshake.request?.id != request.id)
			#expect(controller.history.server.handshake.request != nil)
		}
	}

	@Test("Wire history failures are retryable and cannot exhaust the transcript", arguments: [false, true])
	func failedServerPageCanRetry(labeled: Bool) async throws {
		try await withServerHistoryController(labeled: labeled) { session, channel, controller in
			_ = try #require(session.socket)
			let first = try #require(controller.history.server.handshake.request)
			let label = try outgoingHistoryLabel(on: session)
			let tags = label.map { "@label=\($0) " } ?? ""
			let failure = "\(tags)FAIL CHATHISTORY TEMPORARILY_UNAVAILABLE BEFORE \(channel.name) :Retry later"
			session.connectionDidReceive(failure)
			#expect(controller.history.server.handshake.failed)
			#expect(controller.history.server.handshake.exhaustedBefore == nil)
			#expect(controller.history.server.handshake.request == nil)
			#expect(session.chatHistory.requests.isAvailable(for: channel))
			controller.history.loadOlder()
			await controller.drainRenderJobs()
			let retry = try #require(controller.history.server.handshake.request)
			#expect(retry.id != first.id)
			#expect(!controller.history.server.handshake.failed)
			if labeled {
				session.connectionDidReceive(failure)
				#expect(controller.history.server.handshake.request == retry)
				#expect(!controller.history.server.handshake.failed)
			}
		}
	}

	@Test("A labeled batch admitted before clear cannot complete or prepend into the next generation")
	func retiredServerPageCannotMutateController() async throws {
		try await withServerHistoryController(labeled: true) { session, channel, controller in
			_ = try #require(session.socket)
			let label = try #require(try outgoingHistoryLabel(on: session))
			let identifier = UUID().uuidString
			session.connectionDidReceive("@label=\(label) BATCH +old chathistory \(channel.name)")
			session
				.connectionDidReceive(
					"@batch=old;msgid=\(identifier);time=1970-01-01T00:00:50.000Z :alice!u@h PRIVMSG \(channel.name) :retired page"
				)
			controller.clear()
			await controller.drainRenderJobs()
			controller.print(line("new generation", date: 200))
			await controller.drainRenderJobs()
			controller.history.loadOlder()
			await controller.drainRenderJobs()
			let current = try #require(controller.history.server.handshake.request)
			session.connectionDidReceive("BATCH -old")
			await controller.drainRenderJobs()
			#expect(controller.history.server.handshake.request == current)
			#expect(!controller.history.server.handshake.failed)
			#expect(controller.history.server.handshake.exhaustedBefore == nil)
			#expect(controller.backingView?.displayedLines.map(\.receivedAt) == [Date(timeIntervalSince1970: 200)])
			#expect(!TestAppServices.host.scrollback.duplicates.containsMessageIdentifier(
				identifier,
				forView: channel.uniqueIdentifier
			))
		}
	}

	@Test("An uncorrelated empty batch cannot complete a labeled request")
	func unrelatedEmptyBatchDoesNotExhaust() async throws {
		try await withServerHistoryController(labeled: true) { session, channel, controller in
			_ = try #require(session.socket)
			let request = try #require(controller.history.server.handshake.request)
			session.connectionDidReceive("BATCH +unsolicited chathistory \(channel.name)")
			session.connectionDidReceive("BATCH -unsolicited")
			#expect(controller.history.server.handshake.request == request)
			#expect(controller.history.server.handshake.exhaustedBefore == nil)
		}
	}

	@Test("A duplicate-only wire page is not mistaken for an empty server page")
	func duplicateOnlyServerPageDoesNotExhaust() async throws {
		try await withServerHistoryController(labeled: true) { session, channel, controller in
			_ = try #require(session.socket)
			let label = try #require(try outgoingHistoryLabel(on: session))
			let duplicate = line("already stored", date: 50)
			let identifier = try #require(duplicate.messageIdentifier)
			TestAppServices.host.scrollback.duplicates.indexChatLines([duplicate], forView: channel.uniqueIdentifier)
			for wire in [
				"@label=\(label) BATCH +page chathistory \(channel.name)",
				"@batch=page;msgid=\(identifier);time=1970-01-01T00:00:50.000Z :alice!u@h PRIVMSG \(channel.name) :already stored",
				"BATCH -page",
			] {
				session.connectionDidReceive(wire)
			}
			#expect(controller.history.server.handshake.request == nil)
			#expect(controller.history.server.handshake.exhaustedBefore == nil)
			#expect(!controller.history.server.handshake.failed)
		}
	}

	@Test("Nested labeled wire history reaches the controller prepend path")
	func nestedServerPagePrepends() async throws {
		try await withServerHistoryController(labeled: true) { session, channel, controller in
			_ = try #require(session.socket)
			let label = try #require(try outgoingHistoryLabel(on: session))
			let identifier = UUID().uuidString
			for wire in [
				"@label=\(label) BATCH +wrapper labeled-response",
				"@batch=wrapper BATCH +page chathistory \(channel.name)",
				"@batch=page;msgid=\(identifier);time=1970-01-01T00:00:50.000Z :alice!u@h PRIVMSG \(channel.name) :older",
				"BATCH -page", "BATCH -wrapper",
			] {
				session.connectionDidReceive(wire)
			}
			await controller.drainRenderJobs()
			#expect(controller.history.server.handshake.request == nil)
			#expect(controller.history.server.handshake.exhaustedBefore == nil)
			#expect(controller.backingView?.displayedLines.map(\.receivedAt) == [50, 100]
				.map { Date(timeIntervalSince1970: $0) })
			#expect(TestAppServices.host.scrollback.duplicates.containsMessageIdentifier(
				identifier,
				forView: channel.uniqueIdentifier
			))
			let oldest = try #require(controller.oldestLineNumber)
			let fetch = ScrollbackFetchRequest(
				viewIdentifier: channel.uniqueIdentifier,
				kind: .before(uniqueIdentifier: oldest, fetchLimit: 1, limitToDate: nil)
			)
			/* The fetch takes its turn behind the write the prepend queued, so the
			 row is stored by the time the page is read. */
			let outcome = await TestAppServices.host.scrollback.fetchOutcome(fetch)
			guard case let .page(entries) = outcome else {
				Issue.record("An accepted server row is not a valid local history cursor: \(outcome)")
				return
			}
			#expect(entries.isEmpty)
		}
	}

	private func outgoingHistoryLabel(on session: TestServerSession) throws -> String? {
		let wire = try #require(session.sentLines.compactMap { $0 as? String }
			.last { $0.contains("CHATHISTORY BEFORE ") })
		return try #require(Message(line: wire, on: session)).messageTags?["label"]
	}

	@Test("A msgid-only server can page backward from the displayed message")
	func messageIdentifierHistoryPage() async throws {
		try await withServerHistoryController(labeled: true, messageReferenceTypes: "msgid") { session, _, controller in
			let first = try #require(controller.backingView?.displayedLines.first)
			let identifier = try #require(first.messageIdentifier)
			#expect(session.sentLines.compactMap { $0 as? String }.last?.contains("BEFORE #history msgid=\(identifier) 100") == true)
			let label = try #require(try outgoingHistoryLabel(on: session))
			session.connectionDidReceive("@label=\(label) BATCH +older chathistory #history")
			session
				.connectionDidReceive(
					"@batch=older;msgid=older-\(identifier);time=1970-01-01T00:01:40.000Z :alice!u@h PRIVMSG #history :earlier"
				)
			session.connectionDidReceive("BATCH -older")
			await controller.drainRenderJobs()
			#expect(controller.backingView?.displayedLines.first?.body.plainText == "earlier")
			#expect(controller.history.server.handshake.request == nil)
			controller.history.loadOlder()
			await controller.drainRenderJobs()
			#expect(session.sentLines.compactMap { $0 as? String }.last?.contains("BEFORE #history msgid=older-\(identifier) 100") == true)
		}
	}

	private func withServerHistoryController(
		labeled: Bool,
		messageReferenceTypes: String? = nil,
		_ body: (TestServerSession, Conversation, TranscriptController) async throws -> Void
	) async throws {
		var settings = ChatSettings()
		settings.requestChatHistory = true
		let session = TestServerSession(configDictionary: ["nickname": "me"], nicknamePassword: nil,
		                                fixture: ChatEnvironmentFixture(settings: settings))
		session.enableCapability([.batch, .serverTime, .messageTags, .chatHistory])
		if labeled {
			session.enableCapability(.labeledResponse)
		}
		if let messageReferenceTypes {
			session.supportInfo.processConfigurationData("MSGREFTYPES=\(messageReferenceTypes)")
		}
		let channel = try #require(session.findConversationOrCreate("#history"))
		session.setConnectionTransportForTesting(.connected)
		session.isLoggedIn = true
		session.socket = Connection(config: ConnectionConfig(), onSession: session)
		session.forwardsProcessedMessages = true
		session.linePrintObserver = nil
		let window = window()
		let controller = TranscriptController(item: channel, in: window, historySource: .eager())
		channel.presentation = controller
		defer {
			controller.tearDown(.permanentRemoval)
			session.chatHistory.connectionDidReset()
			session.stopAllTimers()
		}
		_ = controller.ensureBackingView()
		await controller.drainRenderJobs()
		controller.print(line("live", date: 100))
		await controller.drainRenderJobs()
		controller.history.loadOlder()
		await controller.drainRenderJobs()
		try #require(controller.history.server.handshake.request != nil)
		try await body(session, channel, controller)
	}
}
