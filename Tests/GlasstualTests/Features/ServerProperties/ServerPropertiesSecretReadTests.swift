// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import CryptoKit
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// What Server Properties does with the secrets it reads, and with those the
/// keychain refuses to read.
@MainActor
@Suite("Server properties secret reads", .timeLimit(.minutes(1)))
struct ServerPropertiesSecretReadTests {
	private let keychain = KeychainWriteRecorder()

	private static func configuration() -> ServerConfig {
		var config = ServerConfig(connectionName: "Libera")
		config.nickname = "someone"
		// The application's own setting seeds this with empty text.
		config.awayNickname = nil
		config.username = "someone"
		config.realName = "Someone"
		config.serverList = [
			ServerEndpoint(serverAddress: "irc.one.example", serverPort: 6697),
			ServerEndpoint(serverAddress: "irc.two.example", serverPort: 6697),
		]
		return config
	}

	@Test("Loading and submitting without an edit gives back the stored configuration")
	func untouchedConfigurationIsUnchanged() async throws {
		let config = Self.configuration()
		let model = ServerPropertiesModel(config: config)
		model.readSecrets = KeychainReadStub.holding(
			Dictionary(uniqueKeysWithValues: config.keychainItems.map { ($0, "stored") })
		)
		await model.loadSecrets()

		#expect(model.hasUnsavedChanges == false)
		let submitted = try #require(model.submittedConfig())
		#expect(submitted == config)
		#expect(submitted.pendingKeychainEdits.isEmpty)
	}

	@Test("An endpoint promoted to primary shows its own stored password")
	func everyEndpointPasswordIsLoaded() async throws {
		let config = Self.configuration()
		let second = config.serverList[1]
		let model = ServerPropertiesModel(config: config)
		model.readSecrets = KeychainReadStub.holding([second.keychainItem: "second"])
		await model.loadSecrets()
		#expect(model.secretText(.serverPassword).isEmpty)

		model.applyServerList(config.serverList.reversed())

		#expect(model.secretText(.serverPassword) == "second")
		#expect(try #require(model.submittedConfig()).serverList[0].pendingServerPassword == .unchanged)
	}

	@Test("A secret that could not be read cannot be changed until it is",
	      arguments: ServerPropertiesModel.SecretField.allCases)
	func unreadableSecretIsLocked(field: ServerPropertiesModel.SecretField) async throws {
		let model = ServerPropertiesModel(config: Self.configuration())
		model.readSecrets = KeychainReadStub.refusing
		await model.loadSecrets()

		#expect(model.readError(for: field) != nil)
		model.setSecretText("typed", for: field)
		#expect(model.secretText(field).isEmpty)
		#expect(try #require(model.submittedConfig()).pendingKeychainEdits.isEmpty)

		model.readSecrets = KeychainReadStub.empty
		await model.loadSecrets()

		#expect(model.readError(for: field) == nil)
		model.setSecretText("typed", for: field)
		#expect(model.secretText(field) == "typed")
	}

	@Test("A signing key that could not be read is neither replaced nor removed")
	func unreadableSigningKeyIsLocked() async {
		let model = ServerPropertiesModel(config: Self.configuration())
		model.readSecrets = KeychainReadStub.refusing
		await model.loadSecrets()

		#expect(model.signingKeyReadError != nil)
		model.generateSigningKey()
		model.importSigningKey(from: Data(ECDSASigningKey.generate().pemRepresentation.utf8))
		model.removeSigningKey()
		#expect(model.config.pendingSASLSigningKey == .unchanged)
	}

	@Test("Save writes nothing when the keychain cannot say what a secret replaces, and works once it can")
	func saveWaitsForAReadableKeychain() async {
		let session = ServerSession(config: Self.configuration())
		var saved: [ServerConfig] = []
		let editor = ServerPropertiesEditor(session: session) { config, _ in saved.append(config) }
		defer { editor.windowDidClose() }
		editor.credentialPersistence = keychain.persistence
		editor.settingsSaves = ServerConfigSaveQueue()
		editor.model.readSecrets = KeychainReadStub.refusing
		// Typed before the first read has answered, so the field was still open.
		editor.model.setSecretText("typed", for: .nicknamePassword)

		#expect(await editor.save() == false)
		#expect(saved.isEmpty)
		#expect(await keychain.finishedBatches().isEmpty)
		#expect(editor.model.isSaving == false)
		#expect(editor.model.secretText(.nicknamePassword) == "typed")
		#expect(editor.model.hasUnsavedChanges)

		editor.model.readSecrets = KeychainReadStub.empty
		#expect(await editor.save())
		#expect(saved.count == 1)
		#expect(await keychain.finishedBatches() == [
			[session.config.nicknamePasswordKeychainItem: .set("typed")],
		])
		#expect(editor.model.hasUnsavedChanges == false)
	}

	@Test("Save without a secret edit does not depend on the keychain")
	func saveWithoutSecretsIgnoresTheKeychain() async {
		let session = ServerSession(config: Self.configuration())
		var saved: [ServerConfig] = []
		let editor = ServerPropertiesEditor(session: session) { config, _ in saved.append(config) }
		defer { editor.windowDidClose() }
		editor.credentialPersistence = keychain.persistence
		editor.settingsSaves = ServerConfigSaveQueue()
		editor.model.readSecrets = KeychainReadStub.refusing
		editor.model.config.realName = "Someone Else"

		#expect(await editor.save())
		#expect(saved.map(\.realName) == ["Someone Else"])
	}

	@Test("An endpoint password that could not be read is reported and kept")
	func unreadableEndpointPassword() async throws {
		let servers = Self.configuration().serverList
		let model = ServerEndpointListModel()
		model.readSecrets = KeychainReadStub.refusing
		model.replace(with: servers)
		try await Eventually.until("the refused read") { model.passwordReadError != nil }

		#expect(Set(model.passwordReadErrors.keys) == Set(servers.map(\.uniqueIdentifier)))
		#expect(try #require(model.validatedServers()) == servers)

		model.readSecrets = KeychainReadStub.holding([servers[1].keychainItem: "second"])
		model.loadPasswords()
		try await Eventually.until("the second read") { model.passwordReadError == nil }
		#expect(model.entries.map(\.password) == ["", "second"])
	}
}
