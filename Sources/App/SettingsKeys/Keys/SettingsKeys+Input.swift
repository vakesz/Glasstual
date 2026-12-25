// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// The input text field, the keyboard, and tab completion.
	enum Input {
		private static let group = "Input -> "

		static let automaticSpellCheck = SettingsKey(
			group + "Automatic Spell Check",
			default: true,
			shown: .in(.controls, as: .Settings.controlsSpellCheck)
		)

		static let automaticGrammarCheck = SettingsKey(
			group + "Automatic Grammar Check",
			default: true,
			shown: .in(.controls, as: .Settings.controlsGrammarCheck)
		)

		static let automaticSpellCorrection = SettingsKey(
			group + "Automatic Spell Correction",
			default: false,
			shown: .in(.controls, as: .Settings.controlsSpellCorrection)
		)

		static let smartCopyPaste = SettingsKey(
			group + "Smart Copy Paste",
			default: true,
			shown: .in(.controls, as: .Settings.controlsSmartCopyPaste)
		)

		static let smartQuotes = SettingsKey(
			group + "Smart Quotes",
			default: false,
			shown: .in(.controls, as: .Settings.controlsSmartQuotes)
		)

		static let smartDashes = SettingsKey(
			group + "Smart Dashes",
			default: false,
			shown: .in(.controls, as: .Settings.controlsSmartDashes)
		)

		static let smartLinks = SettingsKey(
			group + "Smart Links",
			default: false,
			shown: .in(.controls, as: .Settings.controlsSmartLinks)
		)

		static let dataDetectors = SettingsKey(
			group + "Data Detectors",
			default: false,
			shown: .in(.controls, as: .Settings.controlsDetectDates)
		)

		static let textReplacement = SettingsKey(
			group + "Text Replacement",
			default: true,
			shown: .in(.controls, as: .Settings.controlsTextReplacement)
		)

		static let tabKeyAction = SettingsKey(
			group + "Tab Key Action",
			default: TabKeyAction.nicknameComplete,
			shown: .in(.controls, as: .Settings.controlsTabKeyLabel)
		)

		static let commandWKeyAction = SettingsKey(
			group + "Command+W Key Action",
			default: CommandWShortcutAction.closeWindow,
			shown: .in(.controls, as: .Settings.controlsCommandWLabel)
		)

		static let tabCompletionSuffix = SettingsKey(
			group + "Tab Completion Suffix",
			default: "",
			traits: .unregistered,
			shown: .in(.controls, as: .Settings.controlsCompletionSuffixLabel)
		)

		static let tabCompletionNoWhitespace = SettingsKey(
			group + "Tab Completion No Whitespace",
			default: false,
			shown: .in(.controls, as: .Settings.controlsCompletionAddsSpace)
		)

		static let tabCompletionCutForward = SettingsKey(
			group + "Tab Completion Cut Forward",
			default: false,
			shown: .in(.controls, as: .Settings.controlsCompletionReplacesWord)
		)

		static let focusTextViewOnSelectionChange = SettingsKey(
			group + "Focus Text View On Selection Change",
			default: true,
			shown: .in(.controls, as: .Settings.controlsFocusMessageField)
		)

		static let textViewFontSize = SettingsKey(
			group + "Text View Font Size",
			default: MainWindowTextFontSize.normal,
			shown: .in(.controls, as: .Settings.controlsTextSizeLabel),
			reload: .textFieldFontSize
		)

		static let commandReturnSendsAction = SettingsKey(
			group + "Command Return Sends Action",
			default: true,
			shown: .in(.controls, as: .Settings.controlsCommandReturnAction)
		)

		static let controlEnterSendsMessage = SettingsKey(
			group + "Control Enter Sends Message",
			default: false,
			shown: .in(.controls, as: .Settings.controlsControlEnterSends)
		)

		/// Whether the input history is kept per sidebar selection -- each server
		/// and each conversation its own -- rather than one history for the window.
		static let historyIsPerSelection = SettingsKey(
			group + "History Is Channel Specific",
			default: false,
			shown: .in(.controls, as: .Settings.controlsHistoryPerSelection),
			reload: .inputHistoryScope
		)

		/// Whether text typed and not sent is stored for the next launch. Turning
		/// it off deletes what was stored.
		static let keepsDrafts = SettingsKey(
			group + "Keep Drafts",
			default: true,
			shown: .in(.controls, as: .Settings.controlsKeepsDrafts),
			reload: .inputDrafts
		)

		/// Whether a long paste brings an offer to upload it as a text file.
		static let offersLongPasteUpload = SettingsKey(
			group + "Offer Long Paste Upload",
			default: true,
			shown: .in(.controls, as: .Settings.controlsOffersLongPasteUpload)
		)

		/// Whether a sideways trackpad swipe moves between conversations. The
		/// stored name describes a length because the stored value may be one:
		/// any number reads as on, and zero as off.
		static let swipeBetweenConversations = SettingsKey(
			group + "Swipe Minimum Length",
			default: true,
			shown: .in(.controls, as: .Settings.controlsSwipeBetweenConversations)
		)

		static let userDoubleClickAction = SettingsKey(
			group + "User Double Click Action",
			default: UserDoubleClickAction.startDirectConversation,
			shown: .in(.controls, as: .Settings.controlsUserDoubleClickLabel)
		)

		static let all: [any AnySettingsKey] = [
			automaticSpellCheck, automaticGrammarCheck, automaticSpellCorrection, smartCopyPaste,
			smartQuotes, smartDashes, smartLinks, dataDetectors, textReplacement, tabKeyAction,
			commandWKeyAction, tabCompletionSuffix, tabCompletionNoWhitespace, tabCompletionCutForward,
			focusTextViewOnSelectionChange, textViewFontSize, commandReturnSendsAction,
			controlEnterSendsMessage, historyIsPerSelection, keepsDrafts, offersLongPasteUpload,
			swipeBetweenConversations, userDoubleClickAction,
		]
	}
}

/// What the tab key does in the input field.
enum TabKeyAction: UInt, Sendable {
	case nicknameComplete
	/// Moves to the next sidebar entry with unread lines, of any kind.
	case unreadConversation
	case none
}

extension TabKeyAction: SettingEnum {}

/// What a double click on a name in the member list does.
enum UserDoubleClickAction: UInt, Sendable {
	case whois
	case startDirectConversation
	case insertTextField
}

extension UserDoubleClickAction: SettingEnum {}

/// What Command-W closes.
enum CommandWShortcutAction: UInt, Sendable {
	case closeWindow
	/// Leaves the selected conversation: a part for a channel, a close for
	/// anything else.
	case closeConversation
	case disconnect
	case terminate
}

extension CommandWShortcutAction: SettingEnum {}

/// The size the input field draws its text at.
enum MainWindowTextFontSize: UInt, Sendable {
	case normal = 1
	case large
	case extraLarge
	case humongous
}

extension MainWindowTextFontSize: SettingEnum {}
