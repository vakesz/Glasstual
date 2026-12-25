// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// The Controls row: what the keyboard and the mouse do, and how the input
/// field behaves as it is typed into.
struct ControlsPane: View {
	let model: SettingsModel

	var body: some View {
		Section {
			SettingsToggle(SettingsKeys.Appearance.conversationNavigationIsServerSpecific)
			commandWPicker
			SettingsToggle(
				SettingsKeys.Input.focusTextViewOnSelectionChange,
				note: .Settings.controlsFocusMessageFieldNote
			)
		} header: {
			Text(.Settings.controlsHeadingKeyboard)
		}

		Section {
			doubleClickPicker
			SettingsToggle(SettingsKeys.Appearance.connectOnDoubleClick)
			SettingsToggle(SettingsKeys.Appearance.disconnectOnDoubleClick)
			SettingsToggle(SettingsKeys.Appearance.joinOnDoubleClick)
			SettingsToggle(SettingsKeys.Appearance.leaveOnDoubleClick)
			SettingsToggle(SettingsKeys.Messages.copyOnSelect, note: .Settings.controlsCopyOnSelectNote)
			SettingsToggle(SettingsKeys.Messages.openBrowserInBackground)
			SettingsToggle(SettingsKeys.Input.swipeBetweenConversations)
		} header: {
			Text(.Settings.controlsHeadingMouse)
		}

		Section {
			SettingsToggle(SettingsKeys.Input.automaticSpellCheck)
			SettingsToggle(SettingsKeys.Input.automaticGrammarCheck)
			SettingsToggle(SettingsKeys.Input.automaticSpellCorrection)
			SettingsToggle(SettingsKeys.Input.historyIsPerSelection)
			SettingsToggle(SettingsKeys.Input.keepsDrafts, note: .Settings.controlsKeepsDraftsNote)
			SettingsToggle(SettingsKeys.Input.offersLongPasteUpload, note: .Settings.controlsOffersLongPasteUploadNote)
			SettingsToggle(SettingsKeys.Input.commandReturnSendsAction)
			SettingsToggle(SettingsKeys.Input.controlEnterSendsMessage)
			textSizePicker
			tabKeyPicker
			completionRows
		} header: {
			Text(.Settings.controlsHeadingTextField)
		}

		Section {
			SettingsToggle(SettingsKeys.Input.smartCopyPaste, note: .Settings.controlsSmartCopyPasteNote)
			SettingsToggle(SettingsKeys.Input.smartQuotes)
			SettingsToggle(SettingsKeys.Input.smartDashes)
			SettingsToggle(SettingsKeys.Input.smartLinks)
			SettingsToggle(SettingsKeys.Input.dataDetectors)
			SettingsToggle(SettingsKeys.Input.textReplacement, note: .Settings.controlsTextReplacementNote)
		} header: {
			Text(.Settings.controlsHeadingSubstitutions)
		}
	}

	private var doubleClickPicker: some View {
		Picker(selection: model.settings.binding(for: SettingsKeys.Input.userDoubleClickAction)) {
			Text(.Settings.controlsUserDoubleClickQuery)
				.tag(UserDoubleClickAction.startDirectConversation)
			Text(.Settings.controlsUserDoubleClickWhois)
				.tag(UserDoubleClickAction.whois)
			Text(.Settings.controlsUserDoubleClickInsert)
				.tag(UserDoubleClickAction.insertTextField)
		} label: {
			Text(SettingsKeys.Input.userDoubleClickAction.title)
		}
	}

	private var commandWPicker: some View {
		Picker(selection: model.settings.binding(for: SettingsKeys.Input.commandWKeyAction)) {
			Text(.Settings.controlsCommandWCloseWindow)
				.tag(CommandWShortcutAction.closeWindow)
			Text(.Settings.controlsCommandWPartChannel)
				.tag(CommandWShortcutAction.closeConversation)
			Text(.Settings.controlsCommandWDisconnect)
				.tag(CommandWShortcutAction.disconnect)
			Text(.Settings.controlsCommandWTerminate)
				.tag(CommandWShortcutAction.terminate)
		} label: {
			Text(SettingsKeys.Input.commandWKeyAction.title)
		}
	}

	private var textSizePicker: some View {
		Picker(selection: model.settings.binding(for: SettingsKeys.Input.textViewFontSize)) {
			Text(.Settings.controlsTextSizeNormal)
				.tag(MainWindowTextFontSize.normal)
			Text(.Settings.controlsTextSizeLarge)
				.tag(MainWindowTextFontSize.large)
			Text(.Settings.controlsTextSizeExtraLarge)
				.tag(MainWindowTextFontSize.extraLarge)
			Text(.Settings.controlsTextSizeHumongous)
				.tag(MainWindowTextFontSize.humongous)
		} label: {
			Text(SettingsKeys.Input.textViewFontSize.title)
		}
	}

	private var tabKeyPicker: some View {
		Picker(selection: model.settings.binding(for: SettingsKeys.Input.tabKeyAction)) {
			Text(.Settings.controlsTabKeyNone)
				.tag(TabKeyAction.none)
			Text(.Settings.controlsTabKeyUnread)
				.tag(TabKeyAction.unreadConversation)
			Text(.Settings.controlsTabKeyComplete)
				.tag(TabKeyAction.nicknameComplete)
		} label: {
			Text(SettingsKeys.Input.tabKeyAction.title)
		}
	}

	/// The suffix, with what a completed name looks like as the row's subtitle,
	/// and what completion does around the name.
	@ViewBuilder
	private var completionRows: some View {
		let suffix = SettingsKeys.Input.tabCompletionSuffix

		TextField(text: model.settings.binding(for: suffix)) {
			Text(suffix.title)
			Text(.Settings.controlsCompletionPreview(model.settings[suffix]))
		}
		.accessibilityLabel(Text(.Settings.controlsCompletionSuffixAccessibility))
		SettingsToggle(
			SettingsKeys.Input.tabCompletionNoWhitespace,
			note: .Settings.controlsCompletionAddsSpaceNote,
			isEnabled: model.settings[suffix].isEmpty,
			isOn: model.settings.invertedBinding(for: SettingsKeys.Input.tabCompletionNoWhitespace)
		)
		SettingsToggle(SettingsKeys.Input.tabCompletionCutForward)
	}
}
