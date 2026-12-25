// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** One row of the command palette.

 A value, because what it names can go away while the palette is open: choosing
 a row looks its entry up again. */
struct CommandPaletteEntry: Identifiable, Hashable {
	/// What choosing the row does.
	enum Action: Hashable {
		case conversation(id: String)
		case menuCommand(MenuCommand)
		/// Puts the command in the message field. It is never sent from here.
		case slashCommand(name: String)
		case settings(SettingsPane)
	}

	/// The kinds of row, in the order equally good matches are listed.
	enum Kind: Int {
		case conversation
		case menuCommand
		case slashCommand
		case settings
	}

	let action: Action
	let title: String
	/// The line under the title.
	var detail: String?
	let symbolName: String
	/// What the query is matched against, best first.
	let searchTerms: [String]
	/// The menu item's keyboard shortcut, as a menu draws it.
	var shortcut: String?
	/// Whether the menu item is ticked.
	var isOn = false
	/// Whether choosing the row would do anything now.
	var isEnabled = true
	/// Whether a conversation is on the server the main window has selected.
	var isOnSelectedServer = false

	var id: String {
		switch action {
		case let .conversation(id): "conversation." + id
		case let .menuCommand(command): AccessibilityIdentifier.menu(command)
		case let .slashCommand(name): "slash." + name
		case let .settings(pane): "settings." + pane.rawValue
		}
	}

	var kind: Kind {
		switch action {
		case .conversation: .conversation
		case .menuCommand: .menuCommand
		case .slashCommand: .slashCommand
		case .settings: .settings
		}
	}

	/// What VoiceOver reads for the row.
	var spokenDescription: String {
		var parts = [title]
		if let detail {
			parts.append(detail)
		}
		parts.append(kind.name)
		if isOn {
			parts.append(String(localized: .CommandPalette.isOn))
		}
		if isEnabled == false {
			parts.append(String(localized: .CommandPalette.notAvailable))
		}
		return parts.dropFirst().reduce(title) { String(localized: .CommandPalette.rowAnnouncement($0, $1)) }
	}
}

extension CommandPaletteEntry.Kind {
	var name: String {
		switch self {
		case .conversation: String(localized: .CommandPalette.kindConversation)
		case .menuCommand: String(localized: .CommandPalette.kindMenuCommand)
		case .slashCommand: String(localized: .CommandPalette.kindSlashCommand)
		case .settings: String(localized: .CommandPalette.kindSettings)
		}
	}
}

// MARK: - Conversations

extension CommandPaletteEntry {
	init(conversation: Conversation, selectedSessionID: String?) {
		let session = conversation.associatedSession
		self.init(
			conversationID: conversation.uniqueIdentifier,
			name: conversation.name,
			networkName: session?.networkNameAlt ?? "",
			highlightCount: conversation.nicknameHighlightCount,
			unreadCount: conversation.unreadCount,
			symbolName: ConversationRow.Kind(conversation).glyphSymbolName,
			isOnSelectedServer: session != nil && session?.uniqueIdentifier == selectedSessionID
		)
	}

	/// - Parameter networkName: empty when the conversation has no server, which
	///   leaves its bare name as the title.
	init(
		conversationID: String,
		name: String,
		networkName: String,
		highlightCount: Int = 0,
		unreadCount: Int = 0,
		symbolName: String = "number",
		isOnSelectedServer: Bool = false
	) {
		self.init(
			action: .conversation(id: conversationID),
			title: networkName.isEmpty
				? name
				: String(localized: .CommandPalette.channelOnNetwork(name, networkName)),
			detail: Self.activity(highlights: highlightCount, unread: unreadCount),
			symbolName: symbolName,
			searchTerms: networkName.isEmpty ? [name] : [name, networkName],
			isOnSelectedServer: isOnSelectedServer
		)
	}

	/// What is waiting in a conversation, or nothing at all: a count is worth a
	/// line when there is something to count.
	private static func activity(highlights: Int, unread: Int) -> String? {
		switch (highlights, unread) {
		case (0, 0):
			nil
		case (_, 0):
			String(localized: .CommandPalette.highlightCount(highlights))
		case (0, _):
			String(localized: .CommandPalette.unreadMessageCount(unread))
		default:
			String(localized: .CommandPalette.joinsTwoChannelStatus(
				String(localized: .CommandPalette.highlightCount(highlights)),
				String(localized: .CommandPalette.unreadMessageCount(unread))
			))
		}
	}
}

// MARK: - Slash commands and settings

extension CommandPaletteEntry {
	init(slashCommand: SlashCommandSuggestion, isEnabled: Bool) {
		self.init(
			action: .slashCommand(name: slashCommand.name),
			title: slashCommand.syntax,
			detail: slashCommand.description,
			symbolName: "terminal",
			searchTerms: [slashCommand.name, slashCommand.description],
			isEnabled: isEnabled
		)
	}

	init(settings destination: SettingsDestination) {
		self.init(
			action: .settings(destination.id),
			title: destination.title,
			symbolName: destination.symbolName,
			searchTerms: destination.searchLabels
		)
	}
}
