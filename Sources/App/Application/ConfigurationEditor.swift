// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// What shows the connections and has to follow a saved change.
@MainActor
protocol ConfigurationDisplay: AnyObject {
	func expandSession(_ session: ServerSession)
	func sidebarNeedsRefresh()
	/// Redraws every transcript.
	func reloadTheme()
	func nicknameColorsDidChange()
}

/** Saves what the reader changed about a connection, a channel or a nickname's
 colour. The windows and sheets save through it, and so do `/serverconfig`,
 `/channelconfig` and `/setcolor`, so both store the same thing.

 The chat session and the window are read for each change, because the menus and
 services that hold an editor exist before either does. */
@MainActor
struct ConfigurationEditor {
	let chatSession: () -> ChatSession?
	let display: () -> (any ConfigurationDisplay)?

	/// Saves a Server Properties window: a new connection is created, an
	/// existing one is updated in place.
	func save(server config: ServerConfig, to session: ServerSession?) {
		if let session {
			apply(server: config, to: session)
			return
		}
		guard let chatSession = chatSession() else { return }
		let created = chatSession.createSession(with: config)
		display()?.expandSession(created)
		chatSession.save()
	}

	/// Updates a connection. The transcript is redrawn only where the encoding
	/// changed, because that is what decides how the lines already on screen are
	/// decoded.
	func apply(server config: ServerConfig, to session: ServerSession) {
		let encodingChanged = config.primaryEncoding != session.config.primaryEncoding
		session.updateConfig(config)
		if encodingChanged {
			display()?.reloadTheme()
		}
		display()?.sidebarNeedsRefresh()
		session.chatSession?.save()
	}

	func add(channel config: ConversationConfig, to session: ServerSession) {
		guard let chatSession = chatSession() else { return }
		chatSession.addConversation(with: config, on: session)
		display()?.expandSession(session)
	}

	func apply(channel config: ConversationConfig, to channel: Conversation) {
		channel.updateConfig(config)
		channel.associatedSession?.chatSession?.save()
	}

	/// Redraws whatever draws nicknames after a pinned colour changed.
	func nicknameColorsChanged() {
		display()?.reloadTheme()
		display()?.nicknameColorsDidChange()
	}
}

extension MainWindow: ConfigurationDisplay {
	/// The member list's avatars take their pinned colours from a snapshot the
	/// list reads when its presentation is invalidated.
	func nicknameColorsDidChange() {
		memberList.invalidatePresentation()
	}
}
