// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated extension SettingsKeys {
	/// The input text field, the keyboard, and tab completion.
	enum Input {
		private static let group = "Input -> "

		static let automaticSpellCheck = SettingsKey(group + "Automatic Spell Check", default: true)
		static let automaticGrammarCheck = SettingsKey(group + "Automatic Grammar Check", default: true)
		static let automaticSpellCorrection = SettingsKey(
			group + "Automatic Spell Correction",
			default: false
		)

		static let smartCopyPaste = SettingsKey(group + "Smart Copy Paste", default: true)
		static let smartQuotes = SettingsKey(group + "Smart Quotes", default: false)
		static let smartDashes = SettingsKey(group + "Smart Dashes", default: false)
		static let smartLinks = SettingsKey(group + "Smart Links", default: false)
		static let dataDetectors = SettingsKey(group + "Data Detectors", default: false)
		static let textReplacement = SettingsKey(group + "Text Replacement", default: true)

		static let tabKeyAction = SettingsKey(
			group + "Tab Key Action",
			default: TabKeyAction.nicknameComplete
		)

		static let commandWKeyAction = SettingsKey(
			group + "Command+W Key Action",
			default: CommandWShortcutAction.closeWindow
		)

		static let tabCompletionSuffix = SettingsKey(
			group + "Tab Completion Suffix",
			default: "",
			traits: .unregistered
		)

		static let tabCompletionNoWhitespace = SettingsKey(
			group + "Tab Completion No Whitespace",
			default: false
		)

		static let tabCompletionCutForward = SettingsKey(
			group + "Tab Completion Cut Forward",
			default: false
		)

		static let focusTextViewOnSelectionChange = SettingsKey(
			group + "Focus Text View On Selection Change",
			default: true
		)

		static let textViewFontSize = SettingsKey(
			group + "Text View Font Size",
			default: MainWindowTextFontSize.normal
		)

		static let commandReturnSendsAction = SettingsKey(
			group + "Command Return Sends Action",
			default: true
		)

		static let controlEnterSendsMessage = SettingsKey(
			group + "Control Enter Sends Message",
			default: false
		)
		/// Whether the input history is kept per sidebar selection -- each server
		/// and each conversation its own -- rather than one history for the window.
		static let historyIsPerSelection = SettingsKey(
			group + "History Is Channel Specific",
			default: false
		)
		/// Whether a sideways trackpad swipe moves between conversations. The
		/// stored name describes a length because the stored value may be one:
		/// any number reads as on, and zero as off.
		static let swipeBetweenConversations = SettingsKey(
			group + "Swipe Minimum Length",
			default: true
		)

		static let userDoubleClickAction = SettingsKey(
			group + "User Double Click Action",
			default: UserDoubleClickAction.startDirectConversation
		)

		static let all: [any AnySettingsKey] = [
			automaticSpellCheck, automaticGrammarCheck, automaticSpellCorrection, smartCopyPaste,
			smartQuotes, smartDashes, smartLinks, dataDetectors, textReplacement, tabKeyAction,
			commandWKeyAction, tabCompletionSuffix, tabCompletionNoWhitespace, tabCompletionCutForward,
			focusTextViewOnSelectionChange, textViewFontSize, commandReturnSendsAction,
			controlEnterSendsMessage, historyIsPerSelection, swipeBetweenConversations, userDoubleClickAction,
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

nonisolated extension SettingsKeys {
	/// How the application asks the reader something.
	enum Interaction {
		private static let group = "Interaction -> "

		/// Whether questions open as dialogs or appear in the conversation, and
		/// whether editors open as sheets or as a command in the message field.
		static let style = SettingsKey(group + "Style", default: InteractionStyle.dialogs)

		static let all: [any AnySettingsKey] = [style]
	}
}

/// How the application asks the reader something. The case order is the
/// picker order.
enum InteractionStyle: UInt, CaseIterable, Sendable {
	/// Questions open as alerts and editors as sheets.
	case dialogs = 0
	/// Questions appear in the conversation, answered by a click or a typed
	/// command, and editors open as a command in the message field.
	case conversation = 1
}

extension InteractionStyle: SettingEnum {}

extension InteractionStyle {
	/// What the interaction style picker calls this choice.
	var displayName: LocalizedStringResource {
		switch self {
		case .dialogs: .SettingsLabels.interactionStyleDialogs
		case .conversation: .SettingsLabels.interactionStyleConversation
		}
	}
}

nonisolated extension SettingsKeys {
	/// Command defaults and the "apply to all connections" switches.
	enum Commands {
		private static let group = "Commands -> "
		private static let maximumCommandMessageLength = 1024

		static let amsgAllConnections = SettingsKey(group + "Amsg All Connections", default: false)
		static let awayAllConnections = SettingsKey(group + "Away All Connections", default: false)
		static let clearAllConnections = SettingsKey(group + "Clear All Connections", default: true)
		static let nickAllConnections = SettingsKey(group + "Nick All Connections", default: false)

		static let kickMessage = SettingsKey(
			group + "Kick Message",
			default: "Your behavior is not conducive to the desired environment.",
			validation: { $0.count <= maximumCommandMessageLength }
		)

		static let irCopGlineMessage = SettingsKey(
			group + "IRCop G:Line Message",
			default: "35d Your behavior is not conducive to the desired environment.",
			validation: { $0.count <= maximumCommandMessageLength }
		)

		static let irCopKillMessage = SettingsKey(
			group + "IRCop Kill Message",
			default: "Your behavior is not conducive to the desired environment.",
			validation: { $0.count <= maximumCommandMessageLength }
		)

		static let irCopShunMessage = SettingsKey(
			group + "IRCop Shun Message",
			default: "1d Shunned.",
			validation: { $0.count <= maximumCommandMessageLength }
		)

		static let banFormat = SettingsKey(group + "Ban Format", default: HostmaskBanFormat.whainn)

		static let noticeDestination = SettingsKey(
			group + "Notice Destination",
			default: NoticeSendLocation.serverConsole
		)

		static let giveFocusOnMessageCommand = SettingsKey(
			group + "Give Focus On Message Command",
			default: true
		)

		static let developerMode = SettingsKey(group + "Developer Mode", default: false)

		static let all: [any AnySettingsKey] = [
			amsgAllConnections, awayAllConnections, clearAllConnections, nickAllConnections,
			kickMessage, irCopGlineMessage, irCopKillMessage, irCopShunMessage, banFormat,
			noticeDestination, giveFocusOnMessageCommand, developerMode,
		]
	}
}

/** Where a notice that is not addressed to a conversation is shown.

 Stored as the integer it declares; a stored value with no matching case falls
 back to the key's declared default. */
enum NoticeSendLocation: UInt, Sendable {
	case serverConsole
	case selectedConversation
	case directConversation
}

extension NoticeSendLocation: SettingEnum {}

/// Which parts of a hostmask a generated ban covers.
enum HostmaskBanFormat: UInt, Sendable {
	case whnin
	case whainn
	case whanni
	case exact
}

extension HostmaskBanFormat: SettingEnum {}
