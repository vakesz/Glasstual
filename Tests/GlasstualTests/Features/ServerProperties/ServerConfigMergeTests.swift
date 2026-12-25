// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// What Server Properties keeps of its own edits, and what it takes from the
/// connection, when the connection changed while the window was open.
@MainActor
@Suite("Server configuration merge")
struct ServerConfigMergeTests {
	private let shared = ConversationConfig(name: "#shared")

	private func config(_ conversations: [ConversationConfig]) -> ServerConfig {
		var config = ServerConfig(connectionName: "Libera")
		config.uniqueIdentifier = "libera"
		config.conversationList = conversations
		return config
	}

	private func merged(
		base: [ConversationConfig],
		draft: [ConversationConfig],
		live: [ConversationConfig]
	) -> [ConversationConfig] {
		ServerConfigMerge(base: config(base), live: config(live), foldName: { $0.lowercased() })
			.rebasing(config(draft)).conversationList
	}

	@Test("A channel joined since stays, in the connection's order")
	func joinedElsewhere() {
		let joined = ConversationConfig(name: "#joined")
		#expect(merged(base: [shared], draft: [shared], live: [joined, shared]) == [joined, shared])
	}

	@Test("A channel removed from the connection goes, edited here or not")
	func removedElsewhere() {
		var edited = shared
		edited.autoJoin.toggle()
		#expect(merged(base: [shared], draft: [shared], live: []).isEmpty)
		#expect(merged(base: [shared], draft: [edited], live: []).isEmpty)
	}

	@Test("A channel removed here stays removed")
	func removedHere() {
		#expect(merged(base: [shared], draft: [], live: [shared]).isEmpty)
	}

	@Test("A channel changed here keeps the change; one left alone follows the connection")
	func changedOnEitherSide() {
		var live = shared
		live.defaultTopic = "set elsewhere"
		#expect(merged(base: [shared], draft: [shared], live: [live]) == [live])

		var edited = shared
		edited.defaultTopic = "set here"
		#expect(merged(base: [shared], draft: [edited], live: [live]) == [edited])
	}

	@Test("A mute, level or favorite set elsewhere survives another change made here")
	func settingsMadeElsewhereSurvive() {
		var live = shared
		live.notifications = ConversationNotifications(level: .allMessages, mute: .until(Date(timeIntervalSince1970: 5000)))
		live.isFavorite = true
		var edited = shared
		edited.autoJoin.toggle()

		var expected = live
		expected.autoJoin = edited.autoJoin
		#expect(merged(base: [shared], draft: [edited], live: [live]) == [expected])
	}

	@Test("A mute changed here wins over one set elsewhere, and leaves the level alone")
	func muteChangedHere() {
		var live = shared
		live.notifications = ConversationNotifications(level: .allMessages, mute: .until(Date(timeIntervalSince1970: 5000)))
		var edited = shared
		edited.notifications.mute = .untilTurnedOff

		var expected = live
		expected.notifications.mute = .untilTurnedOff
		#expect(merged(base: [shared], draft: [edited], live: [live]) == [expected])
	}

	/// Every setting a channel stores is carried from the window. A new one that
	/// the merge does not know would be lost on save, and fails here.
	@Test("Every setting changed here is kept")
	func everySettingIsCarried() {
		var edited = shared
		edited.autoJoin.toggle()
		edited.generalEventMessageDisplay = .hide
		edited.ignoreHighlights.toggle()
		edited.inlineMediaDisabled.toggle()
		edited.inlineMediaEnabled.toggle()
		edited.notifications = ConversationNotifications(level: .allMessages, mute: .untilTurnedOff)
		edited.showsUnreadCount.toggle()
		edited.isFavorite.toggle()
		edited.label = "label"
		edited.defaultModes = "+n"
		edited.defaultTopic = "topic"
		edited.pendingSecretKey = .set("key")
		#expect(merged(base: [shared], draft: [edited], live: [shared]) == [edited])
	}

	@Test("A channel the server renamed keeps the new name and the settings given here")
	func renamedElsewhere() throws {
		var renamed = shared
		renamed.name = "#renamed"
		var edited = shared
		edited.defaultTopic = "set here"

		let result = try #require(merged(base: [shared], draft: [edited], live: [renamed]).first)
		#expect(result.name == "#renamed")
		#expect(result.defaultTopic == "set here")
	}

	@Test("A channel added here is appended once")
	func addedHere() {
		let added = ConversationConfig(name: "#added")
		#expect(merged(base: [shared], draft: [shared, added], live: [shared]) == [shared, added])
	}

	@Test("A channel added here and joined there is one channel, under the connection's identifier")
	func addedAndJoined() throws {
		var added = ConversationConfig(name: "#NEW")
		added.defaultTopic = "set here"
		let joined = ConversationConfig(name: "#new")

		let result = merged(base: [], draft: [added], live: [joined])
		#expect(result.count == 1)
		let channel = try #require(result.first)
		#expect(channel.uniqueIdentifier == joined.uniqueIdentifier)
		#expect(channel.name == "#new")
		#expect(channel.defaultTopic == "set here")
	}

	@Test("Direct conversations are the connection's alone")
	func directConversations() {
		let closed = ConversationConfig(name: "closed", type: .direct)
		let opened = ConversationConfig(name: "opened", type: .direct)
		#expect(merged(base: [closed], draft: [closed], live: [opened]) == [opened])
	}

	@Test("What the connection owns is taken from it, and other edits stay")
	func connectionOwnedState() {
		let base = config([])
		var draft = base
		draft.realName = "Edited"
		var live = base
		live.ignoreList = [.newIgnoreEntry(forHostmask: "troll!*@*")]
		live.lastMessageServerTime = 1234
		live.sidebarItemExpanded.toggle()

		let merge = ServerConfigMerge(base: base, live: live, foldName: { $0 })
		var expected = live
		expected.realName = "Edited"
		#expect(merge.rebasing(draft) == expected)
		#expect(merge.rebasedBase == live)
	}
}
