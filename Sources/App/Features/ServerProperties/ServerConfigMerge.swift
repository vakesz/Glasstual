// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/** Brings a configuration being edited up to date with its connection, which
 keeps joining channels and tracking its own state while the window is open.

 The connection owns the address book, its profile, the last message time, the
 sidebar state and the direct conversations. The channel list is shared: what
 the window added, changed or removed since `base` stands, setting by setting
 within a channel, and everything else is the connection's. */
struct ServerConfigMerge {
	/// What the edits started from: the configuration last loaded or saved.
	let base: ServerConfig
	/// What the connection holds now.
	let live: ServerConfig
	/// Folds a channel name the way the server compares names.
	let foldName: (String) -> String

	/// `draft` with everything the connection owns taken from the connection.
	func rebasing(_ draft: ServerConfig) -> ServerConfig {
		var result = takingConnectionState(draft)
		result.conversationList = conversations(rebasing: draft.conversationList)
		return result
	}

	/// The base the rebased draft is compared with. The connection's whole
	/// conversation list goes in, so a channel removed or changed in the window
	/// still counts as an unsaved change.
	var rebasedBase: ServerConfig {
		var result = takingConnectionState(base)
		result.conversationList = live.conversationList
		return result
	}

	private func takingConnectionState(_ config: ServerConfig) -> ServerConfig {
		var result = config
		result.ignoreList = live.ignoreList
		result.serverProfile = live.serverProfile
		result.lastMessageServerTime = live.lastMessageServerTime
		result.sidebarItemExpanded = live.sidebarItemExpanded
		return result
	}

	private func conversations(rebasing draft: [ConversationConfig]) -> [ConversationConfig] {
		let baseByID = Dictionary(base.conversationList.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
		let draftByID = Dictionary(draft.map { ($0.uniqueIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
		let liveIDs = Set(live.conversationList.map(\.uniqueIdentifier))
		let liveNames = Set(live.conversationList.filter { $0.type == .channel }.map { foldName($0.name) })

		let added = draft.filter {
			$0.type == .channel && baseByID[$0.uniqueIdentifier] == nil && !liveIDs.contains($0.uniqueIdentifier)
		}
		let addedByName = Dictionary(added.map { (foldName($0.name), $0) }, uniquingKeysWith: { first, _ in first })

		let kept = live.conversationList.compactMap { current -> ConversationConfig? in
			guard current.type == .channel else { return current }
			// Added here and joined there: one channel, with the settings given
			// here and the identity its history and key are stored under.
			if var edited = addedByName[foldName(current.name)] {
				edited.uniqueIdentifier = current.uniqueIdentifier
				edited.name = current.name
				return edited
			}
			let original = baseByID[current.uniqueIdentifier]
			guard let edited = draftByID[current.uniqueIdentifier] else {
				// Joined since, or removed in the window.
				return original == nil ? current : nil
			}
			guard let original else { return current }
			return Self.applying(edited, since: original, to: current)
		}
		return kept + added.filter { !liveNames.contains(foldName($0.name)) }
	}

	/** `current` with each setting that differs between `original` and `edited`.

	 A channel can be muted, made a favorite or changed in its own properties
	 while the window is open, and saving another setting must not undo that. */
	private static func applying(
		_ edited: ConversationConfig, since original: ConversationConfig, to current: ConversationConfig
	) -> ConversationConfig {
		var result = current

		func apply(_ setting: WritableKeyPath<ConversationConfig, some Equatable>) {
			if edited[keyPath: setting] != original[keyPath: setting] {
				result[keyPath: setting] = edited[keyPath: setting]
			}
		}

		apply(\.autoJoin)
		apply(\.generalEventMessageDisplay)
		apply(\.ignoreHighlights)
		apply(\.inlineMediaDisabled)
		apply(\.inlineMediaEnabled)
		apply(\.notifications.level)
		apply(\.notifications.mute)
		apply(\.showsUnreadCount)
		apply(\.isFavorite)
		apply(\.label)
		apply(\.defaultModes)
		apply(\.defaultTopic)
		apply(\.pendingSecretKey)
		return result
	}
}
