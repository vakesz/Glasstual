// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Settings session archive validation")
struct SettingsSessionArchiveTests {
	@Test("An imported autojoin delay is rejected before the legacy decoder can clamp it",
	      arguments: [-1.0, 60.001, Double.greatestFiniteMagnitude])
	func rejectsOutOfRangeAutojoinDelay(_ delay: Double) async throws {
		let fixture = try SettingsTransferFixture()
		defer { fixture.cleanUp() }
		let session = fixture.session()
		let before = try session.liveSnapshot()
		var configuration = ServerConfig(connectionName: "Imported server")
		configuration.autojoinDelayAfterConnectCommands = delay
		let archive = SettingsArchive.snapshot(from: fixture.stores, sessions: [configuration])
		let url = try fixture.write(archive.encoded())

		await session.prepareImport(from: url)

		#expect(session.errorMessage != nil)
		#expect(session.preview == nil)
		#expect(try session.liveSnapshot().hasSameConfiguration(as: before))
		#expect(try await session.recoveryStore.backups().isEmpty)
	}

	@Test("An accepted autojoin delay survives the archive unchanged", arguments: [0.0, 3.5, 60.0])
	func preservesAcceptedAutojoinDelay(_ delay: Double) throws {
		var configuration = ServerConfig(connectionName: "Imported server")
		configuration.autojoinDelayAfterConnectCommands = delay
		let archive = SettingsArchive(values: [:], unset: [], sessions: [configuration])

		let decoded = try SettingsArchive.decode(archive.encoded())

		#expect(decoded.sessions?.first?.autojoinDelayAfterConnectCommands == delay)
	}

	/// A connection with every field of every record away from its default.
	private static var everyField: [String: PropertyListValue] {
		var session = ServerConfigCodingFieldTests.stored
		session["serverList"] = [[
			"uniqueIdentifier": "server", "serverAddress": "irc.example.test", "serverPort": 8443,
			"prefersSecuredConnection": false, "transport": "websocket", "webSocketPath": "/socket",
		]]
		session["conversationList"] = [[
			"uniqueIdentifier": "channel", "name": "#swift", "type": 0, "autoJoin": false,
			"ignoreGeneralEventMessages": true, "generalEventMessageDisplay": "hide", "ignoreHighlights": true,
			"inlineMediaDisabled": true, "inlineMediaEnabled": true, "pushNotifications": false,
			"showsUnreadCount": false, "isFavorite": true, "label": "Swift", "defaultModes": "+nt",
			"defaultTopic": "Topic",
		]]
		session["highlightList"] = [[
			"uniqueIdentifier": "highlight", "matchKeyword": "release", "matchChannelId": "channel",
			"matchIsExcluded": true,
		]]
		session["ignoreList"] = [[
			"uniqueIdentifier": "ignore", "entryType": 0, "hostmask": "alice!*@*",
			"ignoreClientToClientProtocol": true, "ignoreFileTransferRequests": true,
			"ignoreGeneralEventMessages": true, "ignoreInlineMedia": true, "ignoreNoticeMessages": true,
			"ignorePrivateMessageHighlights": true, "ignorePrivateMessages": true,
			"ignorePublicMessageHighlights": true, "ignorePublicMessages": true, "muteMessages": true,
		], [
			"uniqueIdentifier": "tracking", "entryType": 1, "hostmask": "bob!*@*", "trackUserActivity": true,
		]]
		return session
	}

	@Test("Every declared field survives an encode and a decode")
	func everyFieldSurvives() throws {
		let decoded = try SettingsSessionArchive.decode([.dictionary(Self.everyField)])
		#expect(decoded.ignoredFields.isEmpty)
		let session = try #require(decoded.sessions.first)

		let again = try SettingsSessionArchive.decode([.dictionary(session.dictionaryValue)])

		#expect(again.ignoredFields.isEmpty)
		#expect(again.sessions == [session])
		#expect(session.serverList.first?.webSocketURL == "ws://irc.example.test:8443/socket")
		#expect(session.conversationList.first?.isFavorite == true)
		#expect(session.conversationList.first?.defaultTopic == "Topic")
		#expect(session.highlightList.first?.matchIsExcluded == true)
		#expect(session.ignoreList.map(\.muteMessages) == [true, false])
		#expect(session.ignoreList.map(\.trackUserActivity) == [false, true])
	}

	@Test("A field no record declares is skipped and named, and the rest imports")
	func undeclaredFieldsAreIgnored() throws {
		var dictionary = Self.everyField
		// A discovered network is never imported, so this is a plain server.
		dictionary["bouncerNetwork"] = nil
		dictionary["hideNetworkUnavailabilityNotices"] = true
		dictionary["connectionPrefersIPv4"] = true
		for (list, name) in [("serverList", "laterServerField"), ("conversationList", "laterChannelField")] {
			var entry = try #require(dictionary[list]?.array?.first?.dictionary)
			entry[name] = ["nested": 1]
			dictionary[list] = [.dictionary(entry)]
		}
		let root: [String: PropertyListValue] = [
			"format": .string(SettingsArchive.format), "version": 1,
			"preferences": [:], "unset": [], "clients": [.dictionary(dictionary)],
		]
		let data = try PropertyListSerialization.data(
			fromPropertyList: root.propertyListObject, format: .xml, options: 0
		)

		let archive = try SettingsArchive.decode(data)

		#expect(archive.ignoredKeys == [
			"connectionPrefersIPv4", "hideNetworkUnavailabilityNotices", "laterChannelField", "laterServerField",
		])
		#expect(archive.sessions?.first?.connectionName == "Libera Chat")
		#expect(archive.sessions?.first?.serverList.first?.serverAddress == "irc.example.test")
		#expect(archive.sessions?.first?.conversationList.first?.name == "#swift")
	}

	@Test("A declared field with a value it cannot hold still rejects the document")
	func malformedFieldIsRejected() {
		var dictionary = Self.everyField
		dictionary["autoConnect"] = ["not a switch"]

		#expect(throws: SettingsTransferError.self) {
			try SettingsSessionArchive.decode([.dictionary(dictionary)])
		}
	}
}
