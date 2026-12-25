// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// What an import does to the servers and queries that are running.
@MainActor
@Suite("Configuration transfer over live connections")
struct SettingsTransferConnectionTests {
	private typealias Fixture = SettingsTransferFixture

	@Test("Imported servers have auto-connect cleared while the exported source is unchanged")
	func importedServersDoNotAutoConnect() throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		var configuration = Fixture.config("Automatic source")
		configuration.autoConnect = true
		let source = SettingsArchive.snapshot(from: fixture.stores, sessions: [configuration])
		let archive = try SettingsArchive.decode(source.encoded())
		let plan = try SettingsTransferPlan(
			archive: archive,
			current: SettingsArchive.snapshot(from: fixture.stores, sessions: []),
			mode: .restore
		)
		#expect(source.sessions?.first?.autoConnect == true)
		#expect(plan.result.sessions?.first?.autoConnect == false)
	}

	@Test("Imported query retention is applied before model reconciliation and survives save/reopen",
	      arguments: [SettingsTransferMode.merge, .restore], [false, true])
	func rememberedQueriesSurviveModelImportSaveAndReopen(
		mode: SettingsTransferMode,
		existingSession: Bool
	) async throws {
		let source = try Fixture()
		let target = try Fixture()
		defer { source.cleanUp(); target.cleanUp() }
		source.stores.set(true, for: SettingsKeys.Appearance.rememberDirectConversations)
		target.stores.set(false, for: SettingsKeys.Appearance.rememberDirectConversations)
		var configuration = Fixture.config("Remembered queries")
		let query = ConversationConfig(name: "RememberedPeer", type: .direct)
		configuration.conversationList.append(query)
		let sourceArchive = SettingsArchive.snapshot(from: source.stores, sessions: [configuration])
		let model = ChatEnvironmentFixture(settings: .current(stores: target.stores))
		if existingSession {
			var previous = configuration
			previous.conversationList.removeLast()
			_ = model.chatSession.createSession(with: previous)
		}
		#expect(!model.chatSession.environment.settings.remembersDirectConversations)
		let session = target.session(chatSession: model.chatSession)
		try await session.prepareImport(from: source.write(sourceArchive.encoded()))
		#expect(session.preview != nil)
		session.previewMode = mode
		await session.commitPreview()
		#expect(session.errorMessage == nil)
		let live = try #require(model.chatSession.findSession(withId: configuration.uniqueIdentifier))
		#expect(live.environment.settings.remembersDirectConversations)
		#expect(live.conversationList.map(\.uniqueIdentifier) == configuration.conversationList.map(\.uniqueIdentifier))
		#expect(live.config.conversationList.contains { $0.uniqueIdentifier == query.uniqueIdentifier })
		let reopened = try target.reopenChatSession()
		let restored = try #require(reopened.chatSession.findSession(withId: configuration.uniqueIdentifier))
		#expect(restored.conversationList.map(\.uniqueIdentifier) == configuration.conversationList.map(\.uniqueIdentifier))
		#expect(restored.config.conversationList.contains { $0.uniqueIdentifier == query.uniqueIdentifier })
	}

	@Test("A query-policy-only Merge saves existing live queries on otherwise unchanged sessions")
	func queryPolicyOnlyImportRebuildsSavedLists() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.stores.set(false, for: SettingsKeys.Appearance.rememberDirectConversations)
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let live = model.chatSession.createSession(with: Fixture.config("Existing live query"))
		let query = model.chatSession.createDirectConversation("ExistingPeer", on: live)
		#expect(!live.config.conversationList.contains { $0.uniqueIdentifier == query.uniqueIdentifier })
		let archive = SettingsArchive(
			values: [SettingsKeys.Appearance.rememberDirectConversations.name: true],
			unset: [],
			sessions: [live.config]
		)
		let session = fixture.session(chatSession: model.chatSession)
		try await session.prepareImport(from: fixture.write(archive.encoded()))
		await session.commitPreview()
		#expect(session.errorMessage == nil)
		#expect(live.config.conversationList.contains { $0.uniqueIdentifier == query.uniqueIdentifier })
		let reopened = try fixture.reopenChatSession()
		let restored = try #require(reopened.chatSession.findSession(withId: live.uniqueIdentifier))
		#expect(restored.conversationList.contains { $0.uniqueIdentifier == query.uniqueIdentifier })
	}

	@Test("Cancellation after the QUIT barrier restores the connections it interrupted")
	func cancellationAfterQuitResumesInterruptedConnections() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let live = model.chatSession.createSession(with: Fixture.config("Interrupted transfer"))
		let (credentialGate, credentials) = AsyncStream<Void>.makeStream()
		defer {
			credentials.finish()
			live.cancelPendingSessionTasks()
		}
		live.sessionCredentials.load = { _ in
			for await _ in credentialGate {}
			return KeychainSecrets()
		}
		live.setConnectionTransportForTesting(.connecting)
		let before = SettingsArchive.snapshot(from: fixture.stores, sessions: [live.config])
		let plan = try SettingsTransferPlan(
			archive: SettingsArchive.snapshot(from: fixture.stores, sessions: []),
			current: before,
			mode: .restore
		)
		let commit = SettingsTransferCommit(
			stores: fixture.stores,
			chatSession: model.chatSession,
			closeWait: .seconds(1),
			usesApplication: false,
			liveSnapshot: { throw CancellationError() }
		)

		await #expect(throws: CancellationError.self) { try await commit.apply(plan) }

		#expect(live.isConnecting)
		#expect(live.startup.credentialTask != nil)
	}

	@Test("Restore removes extra live and saved queries without deleting local data", arguments: [false, true])
	func restoreRemovesExtraQueries(rememberDirectConversations: Bool) async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		fixture.stores.set(.boolean(rememberDirectConversations), for: SettingsKeys.Appearance.rememberDirectConversations)
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let live = model.chatSession.createSession(with: Fixture.config("Exact query restore"))
		let session = fixture.session(chatSession: model.chatSession)
		let original = try session.liveSnapshot()
		let backup = try await session.recoveryStore.save(original)
		let extra = model.chatSession.createDirectConversation("ExtraPeer", on: live)
		let presentation = RemovalPresentation()
		extra.presentation = presentation
		let extraConfiguration = extra.config
		#expect(live.conversationList.contains { $0 === extra })
		#expect(live.config.conversationList.contains { $0.uniqueIdentifier == extra.uniqueIdentifier } == rememberDirectConversations)

		await session.prepareRecovery(backup)
		session.previewMode = .restore
		await session.commitPreview()

		#expect(session.errorMessage == nil)
		#expect(session.result != nil)
		let restoredSnapshot = try session.liveSnapshot()
		#expect(Set(restoredSnapshot.values.keys).union(original.values.keys).filter {
			restoredSnapshot.values[$0] != original.values[$0]
		}.sorted().isEmpty)
		#expect(restoredSnapshot.unset == original.unset)
		let restoredSession = try #require(restoredSnapshot.sessions?.first).dictionaryValue
		let originalSession = try #require(original.sessions?.first).dictionaryValue
		#expect(Set(restoredSession.keys).union(originalSession.keys).filter {
			restoredSession[$0] != originalSession[$0]
		}.sorted().isEmpty)
		#expect(restoredSnapshot.hasSameConfiguration(as: original))
		#expect(live.conversationList.map(\.uniqueIdentifier) == original.sessions?.first?.conversationList
			.map(\.uniqueIdentifier))
		#expect(!live.config.conversationList.contains { $0.uniqueIdentifier == extra.uniqueIdentifier })
		#expect(extra.status == .terminated)
		#expect(extra.config == extraConfiguration)
		#expect(presentation.preservedRemovals == 1)
		#expect(presentation.permanentRemovals == 0)
		#expect(presentation.applicationTerminations == 0)
		let reopened = try fixture.reopenChatSession()
		let restored = try #require(reopened.chatSession.findSession(withId: live.uniqueIdentifier))
		#expect(restored.conversationList.map(\.uniqueIdentifier) == live.conversationList.map(\.uniqueIdentifier))
		#expect(!restored.config.conversationList.contains { $0.uniqueIdentifier == extra.uniqueIdentifier })
	}
}
