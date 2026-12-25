// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// A key missing its reload fails silently: the setting is stored and nothing
/// redraws. So the whole table is written out here.
@Suite("Settings reload action mapping")
@MainActor
struct SettingsReloadActionMappingTests {
	@Test("Every action a key can request has a bit of its own")
	func actionsAreDistinct() {
		let actions: [SettingsReloadAction] = [
			.appearance, .dockIconBadges, .highlightKeywords,
			.highlightLogging, .inputHistoryScope, .logTranscripts,
			.memberList, .memberListSortOrder, .memberListUserBadges, .settingsChanged,
			.scrollbackSaveLimit, .scrollbackVisibleLimit, .sidebar, .sidebarUnreadBadges,
			.style, .textDirection, .textFieldFontSize, .transcriptSettings, .serverProfiles, .inputDrafts,
		]

		#expect(Set(actions.map(\.rawValue)).count == actions.count)
	}

	/// What each declared key reloads. A key that is not here reloads nothing.
	private static let expected: [String: SettingsReloadAction] = {
		var expected: [String: SettingsReloadAction] = [
			SettingsKeys.Theme.transcriptTheme.name: .style,
			SettingsKeys.Messages.filterUnicodeTextSpam.name: [.style, .transcriptSettings],
			SettingsKeys.Messages.disableNicknameColorHashing.name: .style,
			SettingsKeys.Messages.showDateChanges.name: [.style, .transcriptSettings],
			SettingsKeys.Messages.showInlineMedia.name: [.style, .transcriptSettings, .memberList],
			SettingsKeys.Messages.showJoinLeave.name: .style,
			SettingsKeys.Messages.rightToLeftFormatting.name: [.style, .textDirection],
			SettingsKeys.Messages.detectHighlightSpam.name: .transcriptSettings,
			SettingsKeys.Messages.showServerProfiles.name: [.serverProfiles, .style, .memberList],
			SettingsKeys.Highlights.matchingMethod.name: .transcriptSettings,
			SettingsKeys.Highlights.matchKeywords.name: .highlightKeywords,
			SettingsKeys.Highlights.excludeKeywords.name: .highlightKeywords,
			SettingsKeys.LinkSchemes.permitAny.name: .transcriptSettings,
			SettingsKeys.LinkSchemes.permittedDefault.name: .transcriptSettings,
			SettingsKeys.LinkSchemes.permitted.name: .transcriptSettings,
			SettingsKeys.Logging.logHighlights.name: .highlightLogging,
			SettingsKeys.Logging.scrollbackSaveLimit.name: .scrollbackSaveLimit,
			SettingsKeys.Logging.scrollbackVisibleLimit.name: .scrollbackVisibleLimit,
			SettingsKeys.Logging.logToDisk.name: .logTranscripts,
			SettingsKeys.Input.textViewFontSize.name: .textFieldFontSize,
			SettingsKeys.Input.historyIsPerSelection.name: .inputHistoryScope,
			SettingsKeys.Input.keepsDrafts.name: .inputDrafts,
			SettingsKeys.Notifications.displayDockBadge.name: .dockIconBadges,
			SettingsKeys.Notifications.publicMessageCountOnDockBadge.name: .dockIconBadges,
			SettingsKeys.Appearance.preferredAppearance.name: .appearance,
			SettingsKeys.Appearance.memberListSortFavorsServerStaff.name: .memberListSortOrder,
			SettingsKeys.Appearance.themesWindowChrome.name: [.sidebar, .memberList],
			SettingsKeys.Badges.sidebarUnreadHighlight.name: .sidebarUnreadBadges,
			SettingsKeys.Sessions.serverSessions.name: .sidebar,
		]
		for badge in UserListModeBadge.allCases {
			expected[badge.settingsKey.name] = [.memberList, .memberListUserBadges]
		}
		return expected
	}()

	@Test("Every declared key reloads exactly what depends on it")
	func everyKeyReloadsWhatDependsOnIt() {
		#expect(Self.expected.keys.allSatisfy { SettingsKeys.key(named: $0) != nil })
		for key in SettingsKeys.allKeys {
			let expected = Self.expected[key.name, default: []].union(.settingsChanged)
			#expect(SettingsReload.action(forKeys: [key.name]) == expected, "\(key.name)")
		}
	}

	@Test("Several keys reload the sum of what each needs, and an undeclared one adds nothing")
	func severalKeysAreCombined() {
		let action = SettingsReload.action(forKeys: [
			SettingsKeys.Logging.logToDisk.name, SettingsKeys.Sessions.serverSessions.name, "Tests -> Undeclared",
		])

		#expect(action == [.logTranscripts, .sidebar, .settingsChanged])
	}

	/** The announcement each owner listens for. A `MainActorMessage` is what
	 makes the reload finish inside the turn that asked for it, and the bridge to
	 and from the notification is spelled out, so it is worth proving that an
	 observer sees the action the poster sent. */
	@Test("The reload request reaches a synchronous observer with its action intact")
	func requestIsDeliveredSynchronously() {
		let center = NotificationCenter()
		let subscriptions = NotificationSubscriptions()
		var received: [SettingsReloadAction] = []

		subscriptions.observeSynchronously(SettingsReloadRequest.self, center: center) { request in
			received.append(request.action)
		}

		let announced: SettingsReloadAction = [.style, .memberList, .settingsChanged]
		center.post(SettingsReloadRequest(action: announced))

		#expect(received == [announced])
		subscriptions.cancelAll()
	}
}
