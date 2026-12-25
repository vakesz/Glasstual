// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
struct SettingsSearchTests {
	@Test("Theme controls are discoverable by their visible localized labels", arguments: [
		LocalizedStringResource.Settings.styleFontLabel,
		.Settings.styleNicknameFormatLabel,
		.Settings.styleTimestampFormatLabel,
		.TranscriptTheme.themeName,
		.TranscriptTheme.layout,
		.TranscriptTheme.bubbles,
		.TranscriptTheme.lineSpacing,
		.TranscriptTheme.messageSpacing,
		.TranscriptTheme.horizontalPadding,
		.TranscriptTheme.background,
		.TranscriptTheme.primaryText,
		.TranscriptTheme.highlightBackground,
		.TranscriptTheme.failure,
		.TranscriptTheme.importTheme,
		.TranscriptTheme.exportTheme,
	])
	func themeControlsAreSearchable(_ label: LocalizedStringResource) throws {
		let destination = try #require(SettingsDestination.row(showing: .style))
		#expect(destination.matches(searchText: String(localized: label)))
	}

	@Test("Search ignores case and spacing, and needs every word")
	func everyWordHasToMatch() throws {
		let identity = try #require(SettingsDestination.row(showing: .defaultIdentity))
		#expect(identity.matches(searchText: "  NICKNAME  "))
		#expect(identity.matches(searchText: "identity nickname"))
		#expect(identity.matches(searchText: "nickname unfindable-setting") == false)
		let controls = try #require(SettingsDestination.row(showing: .controls))
		#expect(controls.matches(searchText: "spell check"))
		#expect(SettingsDestination.builtIn.allSatisfy { $0.matches(searchText: " \n ") })
	}

	@Test("Controls over a key are searchable by the name the key declares", arguments: [
		(SettingsPane.general, SettingsKeys.Connection.disconnectOnSleep),
		(.incomingData, SettingsKeys.Messages.ctcpRevealsClientVersion),
		(.controls, SettingsKeys.Input.smartQuotes),
		(.advanced, SettingsKeys.LinkSchemes.permitAny),
		(.notifications, SettingsKeys.Notifications.announceToVoiceOver),
	])
	func keyControlsAreSearchable(_ pane: SettingsPane, _ key: SettingsKey<Bool>) throws {
		let destination = try #require(SettingsDestination.row(showing: pane))
		#expect(destination.matches(searchText: String(localized: key.title)))
	}

	@Test("Folder and recovery controls are searchable without individual defaults keys", arguments: [
		(SettingsPane.general, LocalizedStringResource.SettingsTransfer.settingsAndRecovery),
		(.general, .SettingsTransfer.importConfiguration),
		(.general, .SettingsTransfer.exportConfiguration),
		(.general, .SettingsTransfer.previewBackup),
		(.general, .SettingsTransfer.showBackups),
		(.fileTransfers, .Settings.fileTransfersDestinationLabel),
		(.fileTransfers, .Settings.downloadDestination),
		(.fileTransfers, .Settings.fileTransfersUseDownloads),
		(.logLocation, .Settings.logLocationFolderLabel),
		(.logLocation, .Settings.transcriptFolder),
	])
	func nonKeyControlsAreSearchable(_ pane: SettingsPane, _ label: LocalizedStringResource) throws {
		let destination = try #require(SettingsDestination.row(showing: pane))
		#expect(destination.matches(searchText: String(localized: label)))
	}
}
