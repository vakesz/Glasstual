// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

/// Which identifiers an imported session keeps, given what the keychain holds
/// and what earlier imports made.
@MainActor
@Suite("Settings credential destinations")
struct SettingsCredentialDestinationsTests {
	private static let example = ServerEndpoint(
		serverAddress: "irc.example.test", serverPort: 6697, prefersSecuredConnection: true
	)

	private func session() -> ServerConfig {
		var config = ServerConfig(connectionName: "Example")
		config.serverList = [Self.example]
		config.conversationList = [ConversationConfig(name: "#test")]
		return config
	}

	private func plan(
		importing imported: ServerConfig..., over current: [ServerConfig], mode: SettingsTransferMode = .merge,
		readSecret: @escaping SettingsCredentialDestinations.ReadSecret = { _ in .absent }
	) throws -> SettingsTransferPlan {
		try SettingsTransferPlan(
			archive: SettingsArchive(values: [:], unset: [], sessions: imported),
			current: SettingsArchive(values: [:], unset: [], sessions: current),
			mode: mode, readSecret: readSecret
		)
	}

	@Test("A secret left behind by a removed network is not picked up", arguments: [
		"session", "secure DCC", "server", "channel",
	])
	func orphanedSecretIsNotClaimed(_ owner: String) throws {
		let imported = session()
		let item = switch owner {
		case "session": imported.nicknamePasswordKeychainItem
		case "secure DCC": imported.dccIdentityKeychainItems[0]
		case "server": imported.serverList[0].keychainItem
		default: imported.conversationList[0].keychainItem
		}

		let made = try #require(try plan(importing: imported, over: []) { $0 == item ? .present("secret") : .absent }
			.result.sessions?.first)

		#expect(Set(made.ownedKeychainItems).isDisjoint(with: imported.ownedKeychainItems))
	}

	@Test("Two networks in one file never share a stored secret", arguments: ["session", "server", "channel"])
	func networksInOneFileAreKeptApart(_ shared: String) throws {
		let first = session()
		var second = session()
		second.serverList[0].serverAddress = "irc.other.test"
		switch shared {
		case "session": second.uniqueIdentifier = first.uniqueIdentifier
		case "server": second.serverList[0].uniqueIdentifier = first.serverList[0].uniqueIdentifier
		default: second.conversationList[0].uniqueIdentifier = first.conversationList[0].uniqueIdentifier
		}

		let made = try #require(try plan(importing: first, second, over: []).result.sessions)

		#expect(made.map { $0.serverList[0].serverAddress } == ["irc.example.test", "irc.other.test"])
		#expect(Set(made[0].ownedKeychainItems).isDisjoint(with: made[1].ownedKeychainItems))
	}

	@Test("A network the keychain holds nothing for keeps its identifiers")
	func unknownNetworkKeepsItsIdentifiers() throws {
		let imported = session()

		let made = try #require(try plan(importing: imported, over: []).result.sessions?.first)

		#expect(made.keychainItems == imported.keychainItems)
	}

	@Test("An import stops when the keychain does not say whether a secret is there")
	func unreadableKeychainStopsTheImport() {
		#expect(throws: KeychainReadError.self) {
			try plan(importing: session(), over: []) { _ in .unreadable(errSecInteractionNotAllowed) }
		}
	}

	@Test("Importing a file again shows what it would take away from the network it made")
	func secondImportIsComparedWithTheFirst() throws {
		let existing = session()
		var imported = existing
		imported.serverList[0].serverAddress = "irc.other.test"
		imported.proxyType = .tor
		let first = try #require(try plan(importing: imported, over: [existing]).result.sessions)
		var weakened = imported
		weakened.serverList[0].prefersSecuredConnection = false
		weakened.proxyType = .none

		let second = try plan(importing: weakened, over: first)

		#expect(second.result.sessions?.map(\.uniqueIdentifier) == first.map(\.uniqueIdentifier))
		#expect(second.riskyChanges == [
			.serverEndpoint(
				server: "Example",
				from: .init(host: "irc.other.test", port: 6697, isEncrypted: true),
				to: .init(host: "irc.other.test", port: 6697, isEncrypted: false),
				outcome: .sameServer
			),
			.routeAbandoned(server: "Example", route: .tor),
		])
	}

	@Test("A network an import made and the user moved does not move back with its password")
	func movedImportedNetworkIsNotOverwritten() throws {
		let existing = session()
		var imported = existing
		imported.serverList[0].serverAddress = "irc.other.test"
		var current = try #require(try plan(importing: imported, over: [existing]).result.sessions)
		current[1].serverList[0].serverAddress = "irc.moved.test"

		let sessions = try #require(try plan(importing: imported, over: current).result.sessions)

		#expect(Array(sessions.prefix(2)) == current)
		#expect(sessions.count == 3)
		#expect(Set(sessions[2].keychainItems).isDisjoint(with: current.flatMap(\.keychainItems)))
	}

	@Test("A server listed with and without encryption is shown without it")
	func repeatedServerShowsTheUnencryptedEntry() throws {
		var existing = session()
		existing.serverList.append(ServerEndpoint(
			serverAddress: "backup.example.test", serverPort: 6697, prefersSecuredConnection: true
		))
		var imported = existing
		imported.serverList.swapAt(0, 1)
		var plain = imported.serverList[0]
		plain.prefersSecuredConnection = false
		imported.serverList.append(plain)

		let risks = try plan(importing: imported, over: [existing]).riskyChanges

		#expect(risks.contains(.serverEndpoint(
			server: "Example",
			from: .init(host: "backup.example.test", port: 6697, isEncrypted: true),
			to: .init(host: "backup.example.test", port: 6697, isEncrypted: false),
			outcome: .sameServer
		)))
	}
}
