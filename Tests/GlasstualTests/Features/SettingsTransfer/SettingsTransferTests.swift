// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// Exporting, importing and backing up a configuration, and what a transfer
/// refuses.
@MainActor
@Suite("Configuration transfer and recovery")
struct SettingsTransferTests {
	private typealias Fixture = SettingsTransferFixture

	@Test("Cancelled transfer preparation publishes no preview or export")
	func cancelledPreparationLeavesSessionIdle() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let session = fixture.session()
		let snapshot = try session.liveSnapshot()
		let url = try fixture.write(snapshot.encoded())
		let preparation = Task { await session.prepareImport(from: url) }
		preparation.cancel()
		await preparation.value
		#expect(session.preview == nil)
		#expect(!session.isBusy)
		#expect(session.errorMessage == nil)
		let export = Task { try await session.exportData() }
		export.cancel()
		await #expect(throws: CancellationError.self) { try await export.value }
		#expect(!session.isBusy)
		#expect(try session.liveSnapshot() == snapshot)
	}

	@Test("A failed backup listing keeps the workflow it happened during")
	func failedBackupListingKeepsWorkflowState() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let backupDirectory = fixture.directory.appendingPathComponent("Backups")
		let session = fixture.session(backupDirectory: backupDirectory)

		let source = try Fixture()
		defer { source.cleanUp() }
		let data = try await source.session().exportData()
		try await session.prepareImport(from: source.write(data))
		await session.commitPreview()
		#expect(session.result?.backup != nil)
		#expect(session.backups.count == 1)

		/* A listing the pane can no longer read must not relabel an import
		 that fully succeeded, nor hold the pane itself when it is idle. */
		try FileManager.default.setAttributes(
			[.posixPermissions: 0o000 as NSNumber], ofItemAtPath: backupDirectory.path
		)
		/* Restore runs before the fixture's own cleanUp can reach the folder. */
		defer {
			try? FileManager.default.setAttributes(
				[.posixPermissions: 0o755 as NSNumber], ofItemAtPath: backupDirectory.path
			)
		}

		await session.refreshBackups()
		#expect(session.result?.summary.isEmpty == false)
		#expect(session.errorMessage == nil)
		#expect(session.backups.count == 1)

		session.acknowledge()
		await session.refreshBackups()
		#expect(session.canStart)
		#expect(session.errorMessage == nil)
	}

	@Test("Complete XML export imports into independent container and standard stores, then recovers the backup")
	func twoStoreRoundTripAndRecovery() async throws {
		let source = try Fixture()
		let target = try Fixture()
		defer { source.cleanUp(); target.cleanUp() }
		let configuration = Fixture.config("Source")
		source.stores.set(.array([.dictionary(configuration.dictionaryValue)]), for: SettingsKeys.Sessions.serverSessions)
		source.stores.set(false, for: SettingsKeys.Messages.showJoinLeave)
		source.stores.set(.array(["test-scheme"]), for: SettingsKeys.LinkSchemes.permitted)
		target.stores.set(true, for: SettingsKeys.LinkSchemes.permitAny)
		target.stores.set("keep this Mac's state", for: SettingsKeys.MainWindow.sidebarSelection)
		let originalSession = Fixture.config("Target")
		target.stores.set(.array([.dictionary(originalSession.dictionaryValue)]), for: SettingsKeys.Sessions.serverSessions)
		let sourceSession = source.session()
		let targetSession = target.session()
		let original = try targetSession.liveSnapshot()
		let data = try await sourceSession.exportData()
		#expect(String(data: data.prefix(100), encoding: .utf8)?.contains("<?xml") == true)
		let decoded = try SettingsArchive.decode(data)
		#expect(decoded.values[SettingsKeys.Connection.confirmQuit.name] == true)
		#expect(decoded.unset.contains(SettingsKeys.LinkSchemes.permitAny.name) == false)
		#expect(decoded.values[SettingsKeys.LinkSchemes.permitAny.name] == nil)
		#expect(decoded.values[SettingsKeys.MainWindow.sidebarSelection.name] == nil)

		try await targetSession.prepareImport(from: source.write(data))
		#expect(targetSession.preview?.mode == .merge)
		let preview = try #require(targetSession.preview)
		#expect(preview.plan?.removedSessions.isEmpty == true)
		targetSession.previewMode = .restore
		#expect(targetSession.preview?.plan?.removedSessions == ["Target"])
		await targetSession.commitPreview()
		#expect(targetSession.errorMessage == nil)
		#expect(targetSession.result?.removedSessions == 1)
		#expect(try targetSession.liveSnapshot().hasSameConfiguration(as: sourceSession.liveSnapshot()))
		#expect(target.stores.standard.stringArray(forKey: SettingsKeys.LinkSchemes.permitted.name) == ["test-scheme"])
		#expect(target.stores.container.object(forKey: SettingsKeys.LinkSchemes.permitted.name) == nil)
		// Allowing every link scheme is this Mac's own decision, so Restore leaves it.
		#expect(target.stores.standard.bool(forKey: SettingsKeys.LinkSchemes.permitAny.name))
		#expect(target.stores.container
			.string(forKey: SettingsKeys.MainWindow.sidebarSelection.name) == "keep this Mac's state")
		let backup = try #require(targetSession.result?.backup)
		#expect(try await targetSession.recoveryStore.read(backup).hasSameConfiguration(as: original))
		await targetSession.prepareRecovery(backup)
		targetSession.previewMode = .restore
		await targetSession.commitPreview()
		#expect(try targetSession.liveSnapshot().hasSameConfiguration(as: original))
		#expect(targetSession.backups.count == 2)
	}

	@Test("One malformed field or inverted port pair prevents every write")
	func invalidWholeDocumentDoesNotMutate() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let session = fixture.session()
		let before = try session.liveSnapshot()
		let invalidPayloads: [(preferences: [String: PropertyListValue], clients: PropertyListValue)] = [
			([SettingsKeys.Logging.scrollbackSaveLimit.name: "-7"], .array([])),
			([SettingsKeys.FileTransfers.portRangeStart.name: 6000,
			  SettingsKeys.FileTransfers.portRangeEnd.name: 5000], .array([])),
			([:], .array([.dictionary(["uniqueIdentifier": "invalid", "serverList": "not an array"])])),
		]
		for payload in invalidPayloads {
			var preferences = before.values
			preferences[SettingsKeys.Messages.showJoinLeave.name] = false
			preferences.merge(payload.preferences) { _, invalid in invalid }
			let document: [String: PropertyListValue] = [
				"format": .string(SettingsArchive.format), "version": .integer(SettingsArchive.version),
				"preferences": .dictionary(preferences), "unset": .init(before.unset.sorted()),
				"clients": payload.clients,
			]
			let data = try PropertyListSerialization.data(
				fromPropertyList: document.propertyListObject,
				format: .xml,
				options: 0
			)
			try await session.prepareImport(from: fixture.write(data))
			#expect(session.preview == nil)
			#expect(session.errorMessage != nil)
			#expect(try session.liveSnapshot() == before)
			#expect(session.backups.isEmpty)
		}
	}

	@Test("Failed backup and a stale preview refuse Restore without changing either store")
	func backupFailureAndStalePreviewPreventMutation() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let blockedDirectory = try fixture.write(Data())
		let session = fixture.session(backupDirectory: blockedDirectory)
		let before = try session.liveSnapshot()
		var archive = before
		archive.values[SettingsKeys.Messages.showJoinLeave.name] = false
		let url = try fixture.write(archive.encoded())
		await session.prepareImport(from: url)
		session.previewMode = .restore
		await session.commitPreview()
		#expect(session.errorMessage != nil)
		#expect(session.result == nil)
		#expect(try session.liveSnapshot() == before)
		let freshSession = fixture.session()
		await freshSession.prepareImport(from: url)
		fixture.stores.set(.array(["changed after preview"]), for: SettingsKeys.LinkSchemes.permitted)
		let changed = try freshSession.liveSnapshot()
		await freshSession.commitPreview()
		#expect(freshSession.result == nil)
		#expect(freshSession.errorMessage != nil)
		#expect(try freshSession.liveSnapshot() == changed)
	}

	@Test("Recovery retains five readable archives across new sessions")
	func recoveryRetention() async throws {
		let fixture = try Fixture()
		defer { fixture.cleanUp() }
		let session = fixture.session()
		let snapshot = try session.liveSnapshot()
		for _ in 0 ..< 8 {
			_ = try await session.recoveryStore.save(snapshot)
		}
		let reopened = fixture.session()
		await reopened.refreshBackups()
		#expect(reopened.backups.count == 5)
		for backup in reopened.backups {
			#expect(try await reopened.recoveryStore.read(backup) == snapshot)
		}
	}

	@Test("Export strips pending secrets, certificates and connect commands without changing the source")
	func portableSessionsDoNotCarrySecrets() {
		var configuration = Fixture.config("Private")
		configuration.pendingNicknamePassword = .set("nickname-password")
		configuration.pendingProxyPassword = .set("proxy-password")
		configuration.identityClientSideCertificate = Data("certificate-reference".utf8)
		configuration.loginCommands = ["msg NickServ identify secret"]
		configuration.serverList[0].pendingServerPassword = .set("server-password")
		configuration.conversationList[0].pendingSecretKey = .set("channel-password")
		let portable = SettingsSessionArchive.portable(configuration)
		#expect(portable.pendingNicknamePassword == .unchanged)
		#expect(portable.pendingProxyPassword == .unchanged)
		#expect(portable.identityClientSideCertificate == nil)
		#expect(portable.serverList[0].pendingServerPassword == .unchanged)
		#expect(portable.conversationList[0].pendingSecretKey == .unchanged)

		/* Connect commands are withheld by removing the key, never by writing an
		 empty list: an omitted list preserves the target's commands while an
		 included empty one clears them. */
		let commands = ServerConfig.CodingKeys.loginCommands.rawValue
		#expect(SettingsSessionArchive.portableDictionary(configuration)[commands] == nil)
		#expect(
			SettingsSessionArchive.portableDictionary(configuration, includeConnectCommands: true)[commands]
				== .array([.string("msg NickServ identify secret")])
		)

		#expect(configuration.loginCommands.count == 1)
		#expect(configuration.identityClientSideCertificate != nil)
	}

	@Test("Input size, depth, duplicate sessions and unsupported envelope versions are rejected")
	func boundedAndVersionedInput() throws {
		#expect(throws: SettingsTransferError.self) {
			try SettingsArchive.decode(Data(count: SettingsArchive.maximumBytes + 1))
		}
		var value: PropertyListValue = false
		for _ in 0 ..< 40 {
			value = .array([value])
		}
		let deep: [String: PropertyListValue] = ["deep": value]
		let data = try PropertyListSerialization.data(
			fromPropertyList: deep.propertyListObject,
			format: .binary,
			options: 0
		)
		#expect(throws: SettingsTransferError.self) { try SettingsArchive.decode(data) }
		let configuration = Fixture.config("Duplicate").dictionaryValue
		#expect(throws: SettingsTransferError.self) {
			try SettingsSessionArchive.decode(.array([.dictionary(configuration), .dictionary(configuration)]))
		}
		let future: [String: PropertyListValue] = ["format": .string(SettingsArchive.format), "version": 999]
		let futureData = try PropertyListSerialization.data(
			fromPropertyList: future.propertyListObject,
			format: .xml,
			options: 0
		)
		#expect(throws: SettingsTransferError.self) { try SettingsArchive.decode(futureData) }
	}

	@Test("Channel event display choices survive settings transfer", arguments: GeneralEventMessageDisplay.allCases)
	func channelEventDisplayTransfers(_ display: GeneralEventMessageDisplay) throws {
		var configuration = Fixture.config("Events")
		configuration.conversationList[0].generalEventMessageDisplay = display
		let archive = SettingsSessionArchive.portableDictionary(configuration)
		let restored = try SettingsSessionArchive.decode(.array([.dictionary(archive)])).sessions

		#expect(restored.first?.conversationList.first?.generalEventMessageDisplay == display)
	}

	@Test("Settings transfer rejects unknown channel event display choices")
	func invalidChannelEventDisplayIsRejected() {
		let configuration = Fixture.config("Events")
		var channel = PropertyListModel.encode(configuration.conversationList[0])
		channel["generalEventMessageDisplay"] = "future-mode"
		var archive = SettingsSessionArchive.portableDictionary(configuration)
		archive["conversationList"] = .array([.dictionary(channel)])

		#expect(throws: SettingsTransferError.self) {
			try SettingsSessionArchive.decode(.array([.dictionary(archive)]))
		}
	}

	@Test("Muted user entries survive settings transfer")
	func mutedUserTransfers() throws {
		var configuration = Fixture.config("Muted user")
		var entry = AddressBookEntry(hostmask: "alice!*@*")
		entry.muteMessages = true
		configuration.ignoreList = [entry]
		let archive = SettingsSessionArchive.portableDictionary(configuration)
		let restored = try SettingsSessionArchive.decode(.array([.dictionary(archive)])).sessions

		#expect(restored.first?.ignoreList.first?.hostmask == "alice!*@*")
		#expect(restored.first?.ignoreList.first?.muteMessages == true)
	}
}
