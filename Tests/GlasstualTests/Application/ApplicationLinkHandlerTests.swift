// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Answers each question with the next scripted answer, repeating the last one,
/// and records what it was asked.
@MainActor
private final class ScriptedLinkPresenter: PromptPresenting {
	private(set) var requests: [AlertRequest] = []
	private(set) var scopes: [PromptScope] = []
	private var answers: [PromptAnswer]

	init(answering responses: AlertResponse..., texts: [String?] = []) {
		answers = responses.enumerated().map { index, response in
			PromptAnswer(
				outcome: AlertOutcome(response: response, isSuppressed: false),
				text: texts.indices.contains(index) ? texts[index] : nil
			)
		}
	}

	func ask(_ request: AlertRequest, about scope: PromptScope) async -> PromptAnswer {
		requests.append(request)
		scopes.append(scope)
		return answers.count > 1 ? answers.removeFirst() : answers[0]
	}

	func withdrawPrompts(inSession _: String, connectionBoundOnly _: Bool) {}
	func withdrawPrompts(inConversation _: String) {}
}

/// What the handler performed and connected, in order.
@MainActor
private final class FollowedLinks {
	private(set) var actions: [ApplicationLink.Action] = []
	private(set) var connections: [ServerConnectionRequest] = []

	func record(_ action: ApplicationLink.Action, _: URL) {
		actions.append(action)
	}

	func connect(_ request: ServerConnectionRequest) {
		connections.append(request)
	}
}

/** A link that reveals something on disk or connects to a server the reader
 does not have is asked about wherever it comes from: another application, a web
 page, a file, or a transcript whose link `NSWorkspace` hands back. */
@MainActor
@Suite("Application link handler", .serialized)
struct ApplicationLinkHandlerTests {
	private let followed = FollowedLinks()

	/// Follows `link` and waits out whatever it asks.
	private func follow(
		_ link: String, prompts: ScriptedLinkPresenter, sessions: [ServerSession] = []
	) async {
		await ApplicationLinkHandler.open(
			link, prompts: prompts, sessions: sessions, connect: followed.connect, perform: followed.record
		)?.value
	}

	private func savedSession() -> TestServerSession {
		let session = TestServerSession()
		session.config.serverList = [ServerEndpoint(
			serverAddress: "irc.example.test", serverPort: 6697, prefersSecuredConnection: true
		)]
		return session
	}

	// MARK: - glasstual:

	@Test("A support-channel link that is cancelled does nothing")
	func cancelledLinkDoesNotPerform() async throws {
		let presenter = ScriptedLinkPresenter(answering: .default)

		await follow("glasstual://support-channel", prompts: presenter)

		let request = try #require(presenter.requests.first)
		#expect(presenter.requests.count == 1)
		#expect(request.body == "glasstual://support-channel")
		#expect(request.suppressionKey == nil)
		#expect(request.defaultButton == PromptStrings.Action.cancel)
		#expect(followed.actions.isEmpty)
	}

	@Test("A support-channel link that is confirmed connects once")
	func confirmedLinkPerformsOnce() async {
		let presenter = ScriptedLinkPresenter(answering: .alternate)

		await follow("glasstual://support-channel", prompts: presenter)

		#expect(presenter.requests.count == 1)
		#expect(followed.actions == [.supportChannel])
	}

	@Test("Every link that reveals a folder or connects is asked about", arguments: [
		"glasstual://application-support-folder", "glasstual://custom-scripts-folder",
		"glasstual://diagnostic-reports-folder", "glasstual://testing-channel",
	])
	func everyConfirmedActionAsks(link: String) async {
		let presenter = ScriptedLinkPresenter(answering: .default)

		await follow(link, prompts: presenter)

		#expect(presenter.requests.map(\.body) == [link])
		#expect(followed.actions.isEmpty)
	}

	/// Spotlight results and Shortcuts open conversations through `goto`, which
	/// changes nothing but the selection.
	@Test("A goto link is followed without asking")
	func gotoIsNotConfirmed() async {
		let presenter = ScriptedLinkPresenter(answering: .default)

		await follow("glasstual://goto/conversation", prompts: presenter)

		#expect(presenter.requests.isEmpty)
		#expect(followed.actions == [.goto])
	}

	// MARK: - irc:

	@Test("A link to a new server names it, and Cancel connects nothing")
	func newServerIsAskedAbout() async throws {
		let presenter = ScriptedLinkPresenter(answering: .default)

		await follow("irc://irc.example.test:6669/chat", prompts: presenter)

		let request = try #require(presenter.requests.first)
		#expect(presenter.requests.count == 1)
		#expect(request.title.contains("irc.example.test"))
		#expect(request.title.contains("#chat"))
		#expect(request.body.contains("6669"))
		#expect(request.defaultButton == PromptStrings.Action.cancel)
		#expect(request.suppressionKey == nil)
		#expect(presenter.scopes.map(\.origin) == [.application])
		#expect(followed.connections.isEmpty)
	}

	@Test("Agreeing to a new server connects once, with what the link carries")
	func confirmedServerConnects() async throws {
		let presenter = ScriptedLinkPresenter(answering: .alternate)

		await follow("ircs://irc.example.test/chat?key=secret", prompts: presenter)

		let connection = try #require(followed.connections.first)
		#expect(presenter.requests.count == 1)
		#expect(followed.connections.count == 1)
		#expect(connection.channels == ["#chat"])
		#expect(connection.channelKey == "secret")
		#expect(connection.options.connectWhenCreated)
	}

	@Test("A saved server is not asked about here")
	func savedServerSkipsTheQuestion() async {
		let presenter = ScriptedLinkPresenter(answering: .default)

		await follow("ircs://irc.example.test/chat,needpass", prompts: presenter, sessions: [savedSession()])

		#expect(presenter.requests.isEmpty)
		#expect(followed.connections.map(\.channels) == [["#chat"]])
	}

	@Test("The secrets a link says are needed are asked for and go into the request")
	func neededSecretsAreAsked() async {
		let presenter = ScriptedLinkPresenter(
			answering: .alternate, .default, .default, texts: [nil, "key", "password"]
		)

		await follow("ircs://irc.example.test/chat,needkey,needpass", prompts: presenter)

		#expect(presenter.requests.map { $0.field?.isSecure == true } == [false, true, true])
		#expect(followed.connections.map(\.channelKey) == ["key"])
		#expect(followed.connections.map(\.serverPassword) == ["password"])
	}

	@Test("A key a saved server's channel needs is still asked for")
	func neededKeyOnASavedServer() async {
		let presenter = ScriptedLinkPresenter(answering: .default, texts: ["key"])

		await follow("ircs://irc.example.test/chat,needkey", prompts: presenter, sessions: [savedSession()])

		#expect(presenter.requests.count == 1)
		#expect(followed.connections.map(\.channelKey) == ["key"])
	}

	@Test("Cancelling a secret drops the link")
	func cancelledSecretDropsTheLink() async {
		let presenter = ScriptedLinkPresenter(answering: .alternate, .alternate)

		await follow("ircs://irc.example.test/chat,needkey,needpass", prompts: presenter)

		#expect(presenter.requests.count == 2)
		#expect(followed.connections.isEmpty)
	}

	@Test("A burst of links from elsewhere asks once, about the last of them")
	func burstAsksOnce() async {
		let presenter = ScriptedLinkPresenter(answering: .alternate)

		let first = ApplicationLinkHandler.open(
			"glasstual://support-channel", prompts: presenter, sessions: [],
			connect: followed.connect, perform: followed.record
		)
		let second = ApplicationLinkHandler.open(
			"irc://irc.example.test/chat", prompts: presenter, sessions: [],
			connect: followed.connect, perform: followed.record
		)
		await first?.value
		await second?.value

		#expect(presenter.requests.count == 1)
		#expect(followed.actions.isEmpty)
		#expect(followed.connections.map(\.channels) == [["#chat"]])
	}
}
