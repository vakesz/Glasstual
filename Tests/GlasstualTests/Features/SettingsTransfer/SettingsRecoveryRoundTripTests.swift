// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// Connect commands, certificate references and private backup files on their
/// way through an import and back out of a recovery.
@MainActor
@Suite("Recovery of local authentication settings")
struct SettingsRecoveryRoundTripTests {
	private typealias Fixture = SettingsTransferFixture

	@Test("A removed server's protected backup restores commands and certificate references after save/reopen")
	func removedSessionRecoveryRestoresLocalAuthenticationConfiguration() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		var configuration = Fixture.config("Recover local authentication")
		configuration.loginCommands = ["mode +i"]
		configuration.identityClientSideCertificate = Data("fixture-certificate-reference".utf8)
		let original = model.chatSession.createSession(with: configuration)
		// Pending secret intent is deliberately not flushed to the Keychain or included in backups.
		original.config.pendingNicknamePassword = .set("fixture-pending-secret")
		let session = fixture.session(chatSession: model.chatSession)
		let removal = SettingsArchive.snapshot(from: fixture.stores, sessions: [])
		try await session.prepareImport(from: fixture.write(removal.encoded()))
		session.previewMode = .restore
		await session.commitPreview()
		#expect(session.errorMessage == nil)
		#expect(model.chatSession.sessions.isEmpty)
		#expect(original.isTerminating)
		let backup = try #require(session.result?.backup)
		let permissions = try FileManager.default.attributesOfItem(atPath: backup.url.path)
		#expect((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o600)
		let protected = try await session.recoveryStore.read(backup)
		#expect(protected.source == .localRecovery)
		#expect(protected.sessions?.first?.loginCommands == configuration.loginCommands)
		#expect(protected.sessions?.first?.identityClientSideCertificate == configuration.identityClientSideCertificate)
		#expect(protected.sessions?.first?.pendingNicknamePassword == .unchanged)
		let bytes = try Data(contentsOf: backup.url)
		#expect(String(data: bytes, encoding: .utf8)?.contains("fixture-pending-secret") == false)
		#expect(throws: SettingsTransferError.self) { try SettingsArchive.decode(bytes) }

		let afterRemoval = try fixture.reopenChatSession()
		#expect(afterRemoval.chatSession.sessions.isEmpty)
		let recovery = fixture.session(chatSession: afterRemoval.chatSession)
		await recovery.prepareRecovery(backup)
		#expect(recovery.preview?.archive.source == .localRecovery)
		recovery.previewMode = .restore
		await recovery.commitPreview()
		#expect(recovery.errorMessage == nil)
		let restored = try #require(afterRemoval.chatSession.findSession(withId: configuration.uniqueIdentifier))
		#expect(restored !== original)
		#expect(restored.config.loginCommands == configuration.loginCommands)
		#expect(restored.config.identityClientSideCertificate == configuration.identityClientSideCertificate)
		#expect(!restored.config.autoConnect && !restored.isConnected && !restored.isConnecting)
		let reopened = try fixture.reopenChatSession()
		let persisted = try #require(reopened.chatSession.findSession(withId: configuration.uniqueIdentifier))
		#expect(persisted.config.loginCommands == configuration.loginCommands)
		#expect(persisted.config.identityClientSideCertificate == configuration.identityClientSideCertificate)

		let portable = try await SettingsArchive.decode(recovery.exportData())
		#expect(portable.omittedConnectCommands.contains(configuration.uniqueIdentifier))
		#expect(portable.sessions?.first?.loginCommands.isEmpty == true)
		#expect(portable.sessions?.first?.identityClientSideCertificate == nil)
		recovery.completeExport(.success(backup.url))
		let optIn = try await SettingsArchive.decode(recovery.exportData(includeConnectCommands: true))
		#expect(optIn.sessions?.first?.loginCommands == configuration.loginCommands)
		#expect(optIn.sessions?.first?.identityClientSideCertificate == nil)
	}

	@Test("Portable omission preserves commands, but included lists and explicit empty lists replace them",
	      arguments: [false, true], [false, true])
	func portableCommandPresenceControlsModelUpdates(includeCommands: Bool, emptyCommands: Bool) async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		var original = Fixture.config("Command presence")
		original.loginCommands = ["mode +i"]
		original.identityClientSideCertificate = Data("existing-local-reference".utf8)
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let live = model.chatSession.createSession(with: original)
		var imported = original
		imported.loginCommands = emptyCommands ? [] : ["whois TestNick"]
		imported.identityClientSideCertificate = Data("must-not-import-reference".utf8)
		let archive = SettingsArchive.snapshot(from: fixture.stores, sessions: [imported])
		let session = fixture.session(chatSession: model.chatSession)
		let data = try archive.encoded(includeConnectCommands: includeCommands)
		let decoded = try SettingsArchive.decode(data)
		#expect(decoded.omittedConnectCommands.contains(original.uniqueIdentifier) == !includeCommands)
		try await session.prepareImport(from: fixture.write(data))
		session.previewMode = .restore
		await session.commitPreview()
		#expect(session.errorMessage == nil)
		let expected = includeCommands ? imported.loginCommands : original.loginCommands
		#expect(live.config.loginCommands == expected)
		#expect(live.config.identityClientSideCertificate == original.identityClientSideCertificate)
		let reopened = try fixture.reopenChatSession()
		#expect(reopened.chatSession.sessions.first?.config.loginCommands == expected)
	}

	@Test("Only private files in the owned backup folder can enter local recovery")
	func recoveryRejectsExternalOrUnprotectedFiles() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let session = fixture.session()
		let backup = try await session.recoveryStore.save(SettingsArchive.snapshot(
			from: fixture.stores,
			sessions: [Fixture.config("Protected")]
		))
		let external = try fixture.write(Data(contentsOf: backup.url))
		let forged = SettingsRecoveryBackup(url: external, created: Date())
		await #expect(throws: SettingsTransferError.self) { try await session.recoveryStore.read(forged) }
		try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: backup.url.path)
		await #expect(throws: CocoaError.self) { try await session.recoveryStore.read(backup) }
	}

	@Test("Local recovery restores explicit empty commands and an absent certificate reference")
	func localRecoveryCanClearAuthenticationConfiguration() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let original = Fixture.config("Empty local authentication configuration")
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let session = fixture.session(chatSession: model.chatSession)
		let backup = try await session.recoveryStore.save(SettingsArchive.snapshot(from: fixture.stores, sessions: [original]))
		var changed = original
		changed.loginCommands = ["mode +i"]
		changed.identityClientSideCertificate = Data("subsequently-added-reference".utf8)
		let live = model.chatSession.createSession(with: changed)
		await session.prepareRecovery(backup)
		session.previewMode = .restore
		await session.commitPreview()
		#expect(session.errorMessage == nil)
		#expect(live.config.loginCommands.isEmpty)
		#expect(live.config.identityClientSideCertificate == nil)
		let reopened = try fixture.reopenChatSession()
		#expect(reopened.chatSession.sessions.first?.config.loginCommands.isEmpty == true)
		#expect(reopened.chatSession.sessions.first?.config.identityClientSideCertificate == nil)
	}

	@Test("Changes to local commands or certificate references invalidate an outstanding import preview")
	func localAuthenticationChangesInvalidatePreview() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let model = ChatEnvironmentFixture(settings: .current(stores: fixture.stores))
		let live = model.chatSession.createSession(with: Fixture.config("Changed local authentication"))
		let session = fixture.session(chatSession: model.chatSession)
		var archive = try session.liveSnapshot()
		archive.values[SettingsKeys.Messages.showJoinLeave.name] = false
		try await session.prepareImport(from: fixture.write(archive.encoded()))
		live.config.loginCommands = ["mode +i"]
		live.config.identityClientSideCertificate = Data("changed-while-previewing".utf8)
		await session.commitPreview()
		#expect(session.result == nil)
		#expect(session.errorMessage != nil)
		#expect(live.config.loginCommands == ["mode +i"])
		#expect(live.config.identityClientSideCertificate == Data("changed-while-previewing".utf8))
		#expect(fixture.stores[SettingsKeys.Messages.showJoinLeave])
	}
}
