// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import SwiftUI
import Testing

@MainActor
@Suite("Server properties editor")
struct ServerPropertiesEditorTests {
	@Test("Reset removes an unresolved client certificate and cancels a pending replacement", .timeLimit(.minutes(1)))
	func resetUnavailableCertificate() async throws {
		let sheet = ServerPropertiesEditor(session: nil) { _, _ in }
		sheet.model.replace(with: Self.configuration(withSecrets: false))
		sheet.model.config.identityClientSideCertificate = Data([1])
		#expect(sheet.model.certificate == nil)
		let (gate, release) = AsyncStream<Void>.makeStream()
		let loading = Task { for await _ in gate {}; return Data([2]) }
		sheet.certificateSelection.resolveReference(using: { await loading.value }, apply: { reference in
			sheet.model.config.identityClientSideCertificate = reference
		})
		let pending = try #require(sheet.certificateSelection.task)
		sheet.resetCertificate()
		release.finish()
		await pending.value
		#expect(!sheet.certificateSelection.isResolvingReference)
		#expect(try #require(sheet.model.submittedConfig()).identityClientSideCertificate == nil)
	}

	@Test("Explicit proxy credentials survive the editor and retain keychain edit intent",
	      arguments: [ConnectionProxyKind.socks5, .HTTP])
	func explicitProxyCredentials(proxyType: ConnectionProxyKind) throws {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: false))
		model.config.proxyType = proxyType
		model.proxyAddress = "proxy.example.test"
		model.proxyPort = "8080"
		model.proxyUsername = "proxy-user"
		model.setSecretText("proxy-secret", for: .proxyPassword)
		let submitted = try #require(model.submittedConfig())
		#expect(submitted.proxyType == proxyType)
		#expect(submitted.proxyAddress == "proxy.example.test")
		#expect(submitted.proxyPort == 8080)
		#expect(submitted.proxyUsername == "proxy-user")
		#expect(submitted.pendingProxyPassword == .set("proxy-secret"))
	}

	@Test("Closing the window suppresses identity enumeration that finishes late", .timeLimit(.minutes(1)))
	func closedCertificateLookupCannotPresent() async throws {
		let sheet = ServerPropertiesEditor(session: nil) { _, _ in }
		let (gate, release) = AsyncStream<Void>.makeStream()
		let loading = Task { for await _ in gate {} }
		let (started, didStart) = AsyncStream<Void>.makeStream()
		var presentations = 0
		sheet.certificateSelection.chooseIdentities(using: {
			didStart.yield(())
			await loading.value
			return []
		}, present: { _ in presentations += 1 })
		let pending = try #require(sheet.certificateSelection.task)
		var iterator = started.makeAsyncIterator()
		_ = await iterator.next()
		sheet.windowDidClose()
		release.finish()
		await pending.value
		#expect(presentations == 0)
		#expect(sheet.certificateSelection.task == nil)
	}

	@Test("Replacing a certificate choice ignores the earlier reference when it arrives late", .timeLimit(.minutes(1)))
	func newerCertificateSelectionWins() async throws {
		let selection = ClientCertificateSelection()
		let (gate, release) = AsyncStream<Void>.makeStream()
		let loading = Task { for await _ in gate {}; return Data([1]) }
		let (started, didStart) = AsyncStream<Void>.makeStream()
		var applied: [Data] = []
		selection.resolveReference(using: {
			didStart.yield(())
			return await loading.value
		}, apply: { applied.append($0) })
		let old = try #require(selection.task)
		var iterator = started.makeAsyncIterator()
		_ = await iterator.next()
		selection.resolveReference(using: { Data([2]) }, apply: { applied.append($0) })
		await selection.task?.value
		release.finish()
		await old.value
		#expect(applied == [Data([2])])
		#expect(!selection.isResolvingReference)
	}

	@Test("Save includes a chosen certificate whose keychain reference is still loading", .timeLimit(.minutes(1)),
	      arguments: [false, true])
	func saveAwaitsSelectedCertificate(sheetCloses: Bool) async throws {
		let (saved, didSave) = AsyncStream<ServerConfig>.makeStream()
		let recorder = CertificateSaveRecorder(saved: didSave)
		let sheet = ServerPropertiesEditor(session: nil, onSave: recorder.record)
		let persistence = KeychainPersistence { _ in }
		let saves = ServerConfigSaveQueue()
		sheet.credentialPersistence = persistence
		sheet.settingsSaves = saves
		sheet.model.replace(with: Self.configuration(withSecrets: false))
		let (gate, release) = AsyncStream<Void>.makeStream()
		let loading = Task { for await _ in gate {}; return Data([3]) }
		sheet.certificateSelection.resolveReference(using: { await loading.value }, apply: { reference in
			sheet.model.config.identityClientSideCertificate = reference
		})
		sheet.submit()
		#expect(sheet.model.isSaving)
		#expect(recorder.savedCount == 0)
		sheet.cancel()
		#expect(sheet.model.isSaving)
		if sheetCloses {
			sheet.windowDidClose()
		}
		#expect(saves.hasPendingSaves)
		let quit = saves.waitForSaves()
		release.finish()
		var iterator = saved.makeAsyncIterator()
		let submitted = try #require(await iterator.next())
		#expect(submitted.identityClientSideCertificate == Data([3]))
		#expect(recorder.savedCount == 1)
		#expect(!sheet.model.isSaving)
		#expect(await quit.value)
	}

	@Test("The draft validates all persisted fields before submission")
	func draftValidation() throws {
		var config = ServerConfig(connectionName: "Libera")
		config.serverList = [ServerEndpoint(serverAddress: "irc.libera.chat", serverPort: 6697)]
		let model = ServerPropertiesModel(config: config)
		let submitted = try #require(model.submittedConfig())
		#expect(submitted.serverList.first?.serverAddress == "irc.libera.chat")
		model.serverPort = "70000"
		#expect(model.submittedConfig() == nil)
		#expect(model.selection == .general)
		#expect(model.validationMessage == CommonValidationStrings.invalidInternetPort)
	}

	/** A new connection opens on empty fields, which are not a connection — but
	 the sheet used to answer that with a popover the moment it was shown. The
	 message waits for a refused save and then follows the fields, so it goes
	 without another press of Save. */
	@Test("The sheet says nothing until a save is refused, and stops once it is fixed")
	func theMessageWaitsForASaveToBeRefused() {
		let model = ServerPropertiesModel(config: ServerConfig())

		#expect(model.validationFault != nil)
		#expect(model.validationMessage == nil)

		#expect(model.validate() == false)
		#expect(model.validationMessage == CommonValidationStrings.invalidServerAddress)
		#expect(model.selection == .general)

		var config = ServerConfig(connectionName: "Libera")
		config.nickname = "someone"
		config.username = "someone"
		config.realName = "Someone"
		config.serverList = [ServerEndpoint(serverAddress: "irc.libera.chat", serverPort: 6697)]
		model.replace(with: config)

		#expect(model.validationFault == nil)
		#expect(model.validationMessage == nil)
	}

	/** SASL was settable only in the onboarding network picker, so a connection
	 added any other way — the New Server sheet, an imported configuration, a
	 `glasstual://` link — was stuck with whatever the default was. The Identity
	 pane binds it now, and the value survives submission either way. */
	@Test("The Identity pane can turn SASL on and off", arguments: [false, true])
	func saslIsSettableFromTheIdentityPane(_ initialValue: Bool) throws {
		var config = Self.configuration(withSecrets: false)
		config.usesSASL = initialValue
		let model = ServerPropertiesModel(config: config)

		#expect(model.config.usesSASL == initialValue)
		#expect(String(localized: .ServerProperties.signInWithSasl).isEmpty == false)

		model.config.usesSASL = !initialValue
		let submitted = try #require(model.submittedConfig())

		#expect(submitted.usesSASL == !initialValue)
	}

	/// Emptying a secret used to write `nil` into the setter, which the keychain
	/// flush read as "nothing to do": the old password stayed in the keychain and
	/// the field read it straight back the next time the sheet opened.
	@Test("Emptying a secret asks for the keychain item to go")
	func emptiedSecretsAreCleared() throws {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: true))
		#expect(model.secretText(.nicknamePassword) == "nick-secret")
		#expect(model.secretText(.proxyPassword) == "proxy-secret")
		#expect(model.secretText(.serverPassword) == "server-secret")

		model.setSecretText("", for: .nicknamePassword)
		model.setSecretText("  ", for: .proxyPassword)
		model.setSecretText("", for: .serverPassword)
		let submitted = try #require(model.submittedConfig())

		#expect(submitted.pendingNicknamePassword == .cleared)
		#expect(submitted.pendingProxyPassword == .cleared)
		#expect(submitted.serverList.first?.pendingServerPassword == .cleared)
	}

	@Test("A secret left alone is written back rather than cleared")
	func untouchedSecretsSurviveSubmission() throws {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: true))

		let submitted = try #require(model.submittedConfig())

		#expect(submitted.pendingNicknamePassword == .set("nick-secret"))
		#expect(submitted.pendingProxyPassword == .set("proxy-secret"))
		#expect(submitted.serverList.first?.pendingServerPassword == .set("server-secret"))
	}

	/** The sheet reads its three secrets from the keychain a moment after it
	 opens, because `SecItemCopyMatching` is synchronous and the main actor is
	 not the place for three of them. Every untouched field used to submit as
	 `.edited("")` — which is `.cleared` — so pressing OK inside that moment
	 deleted the server, NickServ and proxy passwords. */
	@Test("Saving before the keychain answers asks for no change to any secret")
	func savingBeforeSecretsLoadKeepsThem() throws {
		let config = Self.configuration(withSecrets: false)
		let items = try Self.storedSecrets(for: config)
		defer { Self.deleteSecrets(items) }

		let model = ServerPropertiesModel(config: config)
		/* Nothing has answered yet, so the fields are showing secrets they do
		 not have. */
		#expect(model.secretText(.serverPassword).isEmpty)
		#expect(model.secretText(.nicknamePassword).isEmpty)
		#expect(model.secretText(.proxyPassword).isEmpty)

		let submitted = try #require(model.submittedConfig())

		#expect(submitted.pendingNicknamePassword == .unchanged)
		#expect(submitted.pendingProxyPassword == .unchanged)
		#expect(submitted.serverList.first?.pendingServerPassword == .unchanged)
	}

	@Test("Saving after the keychain answers, with nothing typed, asks for no change")
	func savingAfterSecretsLoadKeepsThem() async throws {
		let config = Self.configuration(withSecrets: false)
		let items = try Self.storedSecrets(for: config)
		defer { Self.deleteSecrets(items) }

		let model = ServerPropertiesModel(config: config)
		await model.loadSecrets()

		#expect(model.secretText(.nicknamePassword) == "stored-nickname")
		#expect(model.secretText(.proxyPassword) == "stored-proxy")
		#expect(model.secretText(.serverPassword) == "stored-server")

		let submitted = try #require(model.submittedConfig())

		#expect(submitted.pendingNicknamePassword == .unchanged)
		#expect(submitted.pendingProxyPassword == .unchanged)
		#expect(submitted.serverList.first?.pendingServerPassword == .unchanged)

		/* Emptying a field the person can now see is still what deletes the
		 secret behind it. */
		model.setSecretText("", for: .nicknamePassword)
		model.setSecretText("replacement", for: .serverPassword)

		let edited = try #require(model.submittedConfig())

		#expect(edited.pendingNicknamePassword == .cleared)
		#expect(edited.pendingProxyPassword == .unchanged)
		#expect(edited.serverList.first?.pendingServerPassword == .set("replacement"))
	}

	/// The channel list used to call the keychain once per row every time the
	/// pane was drawn; it answers from the sheet's one read instead, and an
	/// unsaved edit made in the channel sheet wins over what is stored.
	@Test("The channel list marks keys from the sheet's one read and from edits", .timeLimit(.minutes(1)))
	func channelListShowsKeysFromTheLoadedSecrets() async {
		var config = Self.configuration(withSecrets: false)
		let stored = ConversationConfig(name: "#stored")
		let bare = ConversationConfig(name: "#bare")
		config.conversationList = [stored, bare]
		#expect(stored.keychainItem.write("stored-key"))
		defer { stored.keychainItem.delete() }

		let model = ServerPropertiesModel(config: config)

		#expect(model.channelHasSecretKey(stored) == false)

		await model.loadSecrets()

		#expect(model.channelHasSecretKey(stored))
		#expect(model.channelHasSecretKey(bare) == false)

		var cleared = stored
		cleared.pendingSecretKey = .cleared
		var typed = bare
		typed.pendingSecretKey = .set("typed")

		#expect(model.channelHasSecretKey(cleared) == false)
		#expect(model.channelHasSecretKey(typed))
	}

	/// Writes a distinct secret for each of the configuration's three keychain
	/// items, the way a connection the user has already saved carries them.
	private static func storedSecrets(for config: ServerConfig) throws -> [KeychainItem] {
		let server = try #require(config.serverList.first)
		let items: [(KeychainItem, String)] = [
			(config.nicknamePasswordKeychainItem, "stored-nickname"),
			(config.proxyPasswordKeychainItem, "stored-proxy"),
			(server.keychainItem, "stored-server"),
		]

		for (item, password) in items {
			#expect(item.write(password))
		}

		return items.map(\.0)
	}

	private static func deleteSecrets(_ items: [KeychainItem]) {
		for item in items {
			item.delete()
		}
	}

	private static func configuration(withSecrets: Bool) -> ServerConfig {
		var config = ServerConfig(connectionName: "Libera")
		config.nickname = "someone"
		config.username = "someone"
		config.realName = "Someone"
		var server = ServerEndpoint(serverAddress: "irc.libera.chat", serverPort: 6697)
		if withSecrets {
			config.pendingNicknamePassword = .set("nick-secret")
			config.pendingProxyPassword = .set("proxy-secret")
			server.pendingServerPassword = .set("server-secret")
		}
		config.serverList = [server]

		return config
	}

	@Test("Setting a secret field to its current value is not an edit; a different value is",
	      arguments: ServerPropertiesModel.SecretField.allCases)
	func secretEditTracking(field: ServerPropertiesModel.SecretField) {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: false))
		model.setSecretText(model.secretText(field), for: field)
		#expect(model.editedSecretFields.isEmpty)
		model.setSecretText("typed", for: field)
		#expect(model.editedSecretFields == [field])
		#expect(model.secretBinding(field).wrappedValue == "typed")
	}

	@Test("Endpoint editing sees pending primary values without submitting unrelated drafts")
	func endpointEditingUsesPendingPrimary() throws {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: true))
		model.serverAddress = "pending.example.test"
		model.serverPort = "7000"
		model.setSecretText("new-server-secret", for: .serverPassword)
		model.setSecretText("", for: .nicknamePassword)
		model.proxyPort = "not yet valid"
		let servers = try #require(model.serverListForEditing())
		let child = ServerEndpointListModel()
		child.replace(with: servers)
		let primary = try #require(child.entries.first)
		#expect(primary.address == "pending.example.test")
		#expect(primary.port == "7000")
		#expect(primary.password == "new-server-secret")
		#expect(model.config.serverList.first?.serverAddress == "irc.libera.chat")
		#expect(model.proxyPort == "not yet valid")
	}

	@Test("Saving alternate servers preserves unrelated parent drafts and secret clear intent")
	func endpointSavePreservesParentDrafts() throws {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: true))
		model.setSecretText("", for: .nicknamePassword)
		model.setSecretText("replacement-proxy-secret", for: .proxyPassword)
		model.proxyAddress = "pending-proxy.example.test"
		model.proxyPort = "1234"
		model.proxyUsername = "pending-user"
		model.alternateNicknames = "second third"
		model.connectCommands = "/mode +i\n/join #pending"
		model.setSecretText("", for: .serverPassword)
		let child = ServerEndpointListModel()
		try child.replace(with: #require(model.serverListForEditing()))
		#expect(child.entries.first?.password == "")
		child.entries[0].address = "edited.example.test"
		child.entries[0].port = "6699"
		child.entries[0].prefersSecuredConnection = true
		child.addEntry()
		child.entries[1].address = "alternate.example.test"
		child.entries[1].password = "alternate-secret"
		try model.applyServerList(#require(child.validatedServers()))

		#expect(model.serverAddress == "edited.example.test")
		#expect(model.serverPort == "6699")
		#expect(model.primaryServerIsSecured)
		#expect(model.secretText(.nicknamePassword) == "")
		#expect(model.secretText(.proxyPassword) == "replacement-proxy-secret")
		#expect(model.proxyAddress == "pending-proxy.example.test")
		#expect(model.proxyPort == "1234")
		#expect(model.proxyUsername == "pending-user")
		#expect(model.alternateNicknames == "second third")
		#expect(model.connectCommands == "/mode +i\n/join #pending")
		let submitted = try #require(model.submittedConfig())
		#expect(submitted.pendingNicknamePassword == .cleared)
		#expect(submitted.pendingProxyPassword == .set("replacement-proxy-secret"))
		#expect(submitted.serverList.first?.pendingServerPassword == .cleared)
		#expect(submitted.serverList.last?.pendingServerPassword == .set("alternate-secret"))
	}

	@Test("Endpoint handoff rejects an invalid primary port without replacing it with a saved port")
	func endpointHandoffDoesNotLoseInvalidPort() {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: true))
		model.serverPort = "70000"
		#expect(model.serverListForEditing() == nil)
		#expect(model.serverPort == "70000")
		#expect(model.validationMessage == CommonValidationStrings.invalidInternetPort)
	}

	@Test("Endpoint handoff checks the WebSocket path, and complains about no other pane")
	func endpointHandoffChecksOnlyTheEndpoint() {
		let model = ServerPropertiesModel(config: Self.configuration(withSecrets: false))
		model.config.nickname = ""
		#expect(model.serverListForEditing() != nil)
		#expect(model.validationMessage == nil)

		model.primaryServerTransport = .webSocket
		model.primaryWebSocketPath = "no slash"
		#expect(model.serverListForEditing() == nil)
		#expect(model.validationMessage == String(localized: .ServerProperties.invalidWebSocketPath))
	}

	@Test("Promoting an alternate endpoint keeps each endpoint's own secret intent")
	func promotedEndpointKeepsItsSecret() throws {
		var config = Self.configuration(withSecrets: true)
		config.serverList.append(ServerEndpoint(serverAddress: "alternate.example.test", serverPort: 6697,
		                                        pendingServerPassword: .set("alternate-secret")))
		let model = ServerPropertiesModel(config: config)
		model.setSecretText("", for: .serverPassword)
		var servers = try #require(model.serverListForEditing())
		servers.swapAt(0, 1)
		model.applyServerList(servers)
		#expect(model.secretText(.serverPassword) == "alternate-secret")
		let submitted = try #require(model.submittedConfig())
		#expect(submitted.serverList[0].pendingServerPassword == .set("alternate-secret"))
		#expect(submitted.serverList[1].pendingServerPassword == .cleared)
	}

	@Test("Identity fields accept what IRC accepts and nothing else")
	func identityValidationMatchesIRCRestrictions() {
		#expect("valid_nick".isHostmaskNickname)
		#expect("invalid nickname".isHostmaskNickname == false)
		#expect("valid-user".isHostmaskUsername)
		#expect("invalid user".isHostmaskUsername == false)
		#expect(ServerPropertiesValidation.invalidAlternateNickname(in: "") == nil)
		#expect(ServerPropertiesValidation.invalidAlternateNickname(in: "   ") == nil)
		#expect(ServerPropertiesValidation.invalidAlternateNickname(in: "first second") == nil)
		// The message names the one that failed, so the check reports it.
		#expect(ServerPropertiesValidation.invalidAlternateNickname(in: "first invalid!nick") == "invalid!nick")
	}

	@Test("An endpoint needs a host that resolves as a name or an address, and a port in range")
	func endpointValidationRejectsInvalidAddressesAndPorts() {
		#expect("irc.libera.chat".isValidInternetAddress)
		#expect("2001:db8::1".isValidInternetAddress)
		#expect("not a host".isValidInternetAddress == false)
		#expect("6697".isValidInternetPort)
		#expect("0".isValidInternetPort == false)
		#expect("70000".isValidInternetPort == false)
	}

	@Test("A disconnect message stays inside the protocol's length limit and on one line")
	func disconnectMessageValidationPreservesProtocolLimit() {
		#expect(ServerPropertiesValidation.isLeavingComment(String(repeating: "a", count: 390)))
		#expect(ServerPropertiesValidation.isLeavingComment(String(repeating: "a", count: 391)) == false)
		#expect(ServerPropertiesValidation.isLeavingComment("first\nsecond") == false)
		/* 130 three-byte characters are 390 bytes, and one more is over the
		 limit however few characters it looks like. */
		#expect(ServerPropertiesValidation.isLeavingComment(String(repeating: "€", count: 130)))
		#expect(ServerPropertiesValidation.isLeavingComment(String(repeating: "€", count: 131)) == false)
	}
}

@MainActor
private final class CertificateSaveRecorder {
	let saved: AsyncStream<ServerConfig>.Continuation
	private(set) var savedCount = 0

	init(saved: AsyncStream<ServerConfig>.Continuation) {
		self.saved = saved
	}

	func record(_ config: ServerConfig, _: ServerSession?) {
		savedCount += 1
		saved.yield(config)
		saved.finish()
	}
}
