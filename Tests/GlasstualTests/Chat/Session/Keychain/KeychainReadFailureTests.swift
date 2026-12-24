// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Security
import Testing

/// What happens when the keychain refuses to say whether a secret is stored.
@MainActor
@Suite("Keychain read failures", .timeLimit(.minutes(1)))
struct KeychainReadFailureTests {
	private let fixture = ChatEnvironmentFixture()
	private let keychain = KeychainWriteRecorder()

	init() {
		fixture.environment.services.credentialPersistence = keychain.persistence
		fixture.output.answersManually = true
	}

	// MARK: - Connecting

	@Test("A connection whose secrets cannot be read stops before opening a socket and asks")
	func unreadableSecretsStopTheConnection() async throws {
		let session = makeSession()
		session.sessionCredentials.load = Self.refuse

		try await connectUntilAsked(session)

		#expect(session.socket == nil)
		#expect(session.connectionState.transport == .idle)
		#expect(session.reconnect.isEnabled == false)
		#expect(!session.sessionCredentials.hasResolved(session.config.nicknamePasswordKeychainItem))
		#expect(await keychain.finishedBatches().isEmpty)

		let request = try #require(fixture.output.presentedAlerts.first)
		#expect(request.escapeButton == .alternate)
		#expect(request.keywords == [.default: .retry, .alternate: .cancel])
	}

	@Test("Retry reads the keychain again and connects to the same server")
	func retryConnectsToTheSameServer() async throws {
		let session = makeSession()
		defer { session.disconnect() }
		session.sessionCredentials.load = Self.refuse
		try await connectUntilAsked(session)
		let chosen = try #require(session.endpoints.lastIndex)
		session.sessionCredentials.load = { items in
			KeychainSecrets(values: Dictionary(items.map { ($0, "stored") }, uniquingKeysWith: { _, newest in newest }))
		}

		try answer(.default)
		try await Eventually.until("the retried connection") { session.socket != nil }

		#expect(session.endpoints.lastIndex == chosen)
		#expect(session.socket?.config.serverAddress == "127.0.0.1")
		#expect(session.sessionNicknamePassword == "stored")
		#expect(fixture.output.presentedAlerts.count == 1)
	}

	@Test("Retry goes back to the endpoint a command asked for")
	func retryKeepsTheRequestedEndpoint() async throws {
		let session = makeSession()
		defer { session.disconnect() }
		session.endpoints.pending = PendingIRCEndpoint(
			host: "command.invalid", port: 6697, secured: true, origin: nil, reason: .userCommand
		)
		var printed: [String] = []
		session.linePrintObserver = { printed.append($0.messageBody) }
		session.sessionCredentials.load = Self.refuse
		try await connectUntilAsked(session)

		try answer(.default)
		try await Eventually.until("the second question") { fixture.output.presentedAlerts.count == 2 }

		let attempt = String(localized: .IRC.connectingToOnPort("command.invalid", "6697"))
		#expect(printed.filter { $0 == attempt }.count == 2)
	}

	@Test("Cancel leaves the session disconnected")
	func cancelDoesNotReconnect() async throws {
		let session = makeSession()
		let reads = ReadCounter()
		session.sessionCredentials.load = { items in
			await reads.increment()
			return await Self.refuse(items)
		}
		try await connectUntilAsked(session)

		try answer(.alternate)
		// Everything the answer started has run once the scheduled work has.
		for _ in 0 ..< 100 {
			await Task.yield()
		}

		#expect(await reads.count == 1)
		#expect(session.connectionState.transport == .idle)
		#expect(session.socket == nil)
	}

	@Test("A secret the user has just typed does not need to be read")
	func pendingEditReplacesAnUnreadableSecret() async throws {
		let session = makeSession()
		defer { session.disconnect() }
		session.config.pendingNicknamePassword = .set("typed")
		let item = session.config.nicknamePasswordKeychainItem
		session.sessionCredentials.load = { _ in
			KeychainSecrets(failures: [item: errSecInteractionNotAllowed])
		}

		session.connect()
		try await #require(session.startup.credentialTask).value

		#expect(session.socket != nil)
		#expect(session.sessionNicknamePassword == "typed")
		#expect(fixture.output.presentedAlerts.isEmpty)
	}

	// MARK: - A channel added to a live connection

	@Test("A channel key that cannot be read stays unknown and is not overwritten")
	func unreadableChannelKeyStaysUnresolved() async throws {
		let session = TestServerSession(configDictionary: [:], nicknamePassword: nil, fixture: fixture)
		session.sessionCredentials.load = Self.refuse
		let channel = try #require(session.findConversationOrCreate("#keyed"))
		session.setConnectionTransportForTesting(.connected)
		defer { session.cancelPendingSessionTasks() }
		let item = channel.config.keychainItem

		session.resolveSecretKey(for: channel)
		await session.startup.channelCredentialTasks[item]?.value

		#expect(!session.sessionCredentials.hasResolved(item))
		#expect(channel.config.pendingSecretKey == .unchanged)
		#expect(session.printedLines.count == 1)
		#expect(await keychain.finishedBatches().isEmpty)

		session.sessionCredentials.load = { _ in KeychainSecrets(values: [item: "stored"]) }
		session.resolveSecretKey(for: channel)
		await session.startup.channelCredentialTasks[item]?.value

		#expect(session.sessionCredentials.password(for: item) == "stored")
	}

	// MARK: - Copying and comparing

	@Test("A server is not duplicated without the secrets it could not read")
	func duplicateNeedsEverySecret() async throws {
		var config = ServerConfig()
		config.serverList = [ServerEndpoint(serverAddress: "127.0.0.1")]
		let refused = config.proxyPasswordKeychainItem
		let load: @Sendable ([KeychainItem]) async -> KeychainSecrets = { _ in
			KeychainSecrets(failures: [refused: errSecInteractionNotAllowed])
		}

		let error = await #expect(throws: KeychainReadError.self) {
			try await KeychainSecretLoader.duplicate(config, load: load)
		}
		#expect(error?.items == [refused])
		#expect(error?.status == errSecInteractionNotAllowed)

		config.pendingProxyPassword = .set("typed")
		let duplicate = try await KeychainSecretLoader.duplicate(config, load: load)
		#expect(duplicate.pendingProxyPassword == .set("typed"))
	}

	@Test("A connection is reused only when its password is confirmed", arguments: [true, false])
	func unreadablePasswordPreventsReuse(isReadable: Bool) async throws {
		let session = makeSession()
		let item = try #require(session.config.serverList.first).keychainItem
		session.sessionCredentials.load = { items in
			isReadable ? KeychainSecrets(values: [item: "requested"]) : await Self.refuse(items)
		}
		let request = try #require(ServerConnectionRequest.parse(
			"-SSL 127.0.0.1:1 requested", channels: nil,
			options: ServerConnectionOptions(
				connectWhenCreated: false, mergeConnectionIfPossible: true, selectFirstChannelAdded: false
			)
		))
		var merged = 0
		var created = 0

		await ServerConnectionResolution.resolve(
			using: request,
			sessions: { [session] },
			confirmMerge: { _, _, _ in .useExisting },
			mergeConnection: { _, _ in merged += 1 },
			createConnection: { _ in created += 1 }
		)

		#expect(merged == (isReadable ? 1 : 0))
		#expect(created == (isReadable ? 0 : 1))
	}

	// MARK: - Helpers

	private nonisolated static func refuse(_ items: [KeychainItem]) async -> KeychainSecrets { // nonisolated: pure
		KeychainSecrets(failures: Dictionary(
			items.map { ($0, errSecInteractionNotAllowed) },
			uniquingKeysWith: { _, newest in newest }
		))
	}

	/// A session whose first server refuses connections, with another after it
	/// that a retry must not move on to.
	private func makeSession() -> ServerSession {
		var config = ServerConfig()
		config.serverList = [
			ServerEndpoint(serverAddress: "127.0.0.1", serverPort: 1, prefersSecuredConnection: true),
			ServerEndpoint(serverAddress: "fallback.invalid"),
		]
		return ServerSession(config: config, environment: fixture.environment)
	}

	private func connectUntilAsked(_ session: ServerSession) async throws {
		session.connect()
		await session.startup.credentialTask?.value
		try await Eventually.until("the question") { fixture.output.presentedAlertCompletions.count == 1 }
	}

	private func answer(_ response: AlertResponse) throws {
		let complete = try #require(fixture.output.presentedAlertCompletions.last)
		complete(AlertOutcome(response: response, isSuppressed: false))
	}
}

private actor ReadCounter {
	private(set) var count = 0

	func increment() {
		count += 1
	}
}
