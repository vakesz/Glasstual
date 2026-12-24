// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** What the transcript can ask the rest of the window to do, and the menus it
 borrows from it.

 Joining a channel, opening a conversation, setting a topic, reacting and
 sending a dropped file are all the window's commands: the transcript is where
 the reader raises them, not where they are carried out. A struct of closures
 rather than a reference to the menu controller, so everything the transcript
 needs from the window is named here and a transcript can be built in a test
 with no application delegate at all.

 ``menuController()`` is the composition the application uses; the empty
 defaults are what a transcript with nowhere to send its commands does. */
@MainActor
struct TranscriptCommandSink {
	var joinChannel: (String) -> Void = { _ in }
	/// Opens a conversation with the nickname the reader double-clicked.
	var openConversation: (String) -> Void = { _ in }
	var modifyTopic: () -> Void = {}
	var react: (MessageMenuContext) -> Void = { _ in }
	var sendDroppedFiles: ([String]) -> Void = { _ in }
	/// Whether a file dropped now would have a recipient. A drop is highlighted
	/// and accepted only while this holds.
	var acceptsDroppedFiles: () -> Bool = { false }
	/// The window's menu for a channel name, whose items the transcript copies.
	var channelNameMenu: () -> NSMenu? = { nil }
	/// The window's menu for a link.
	var linkMenu: () -> NSMenu? = { nil }
	/// The window's menu for a member, which the member list raises as well.
	var memberMenu: () -> NSMenu? = { nil }
	var messageReplyItems: (
		_ messageIdentifier: String,
		_ nickname: String?,
		_ excerpt: String?
	) -> [NSMenuItem] = { _, _, _ in [] }
	/// "Reply Privately" for a channel line from another member, or nothing.
	var privateReplyItem: (
		_ nickname: String,
		_ messageIdentifier: String?,
		_ excerpt: String?
	) -> NSMenuItem? = { _, _, _ in nil }
	/// Requests the pack a bot's line offers, or asks the bot about it, on the
	/// connection the transcript belongs to.
	var requestXDCCPack: (_ session: ServerSession, _ pack: XDCCPackReference, _ info: Bool) -> Void = { _, _, _ in }
	/// Puts a command in the message field, and answers whether it did: only a
	/// conversation the window is showing can take one.
	var prefillInput: (
		_ command: String,
		_ selection: NSRange?,
		_ conversation: Conversation
	) -> Bool = { _, _, _ in false }

	/** The menu controller the application delegate holds, or nothing before it
	 has one — which is every test that builds a transcript without an
	 application. The one place this feature names it. */
	private static var menuActionController: MenuActionController? {
		AppServices.delegate?.menuController
	}

	/// The sink the window composes: every command the transcript raises is one
	/// the menu controller already answers for the selected conversation.
	static func menuController() -> Self {
		Self(
			joinChannel: { menuActionController?.joinChannel(named: $0) },
			openConversation: { nickname in
				guard let controller = menuActionController else { return }
				controller.context.pointedNickname = nickname
				controller.memberInTranscriptDoubleClicked()
			},
			modifyTopic: { menuActionController?.showChannelModifyTopicSheet(nil) },
			react: { context in
				/* The command reads its context off the sender, which is how
				 every other caller of it raises it. */
				let sender = NSMenuItem()
				sender.representedObject = context
				menuActionController?.reactToMessage(sender)
			},
			sendDroppedFiles: { menuActionController?.sendDroppedFilesToSelectedConversation($0) },
			acceptsDroppedFiles: { menuActionController?.acceptsDroppedFiles ?? false },
			channelNameMenu: { menuActionController?.transcriptChannelNameMenu },
			linkMenu: { menuActionController?.transcriptURLMenu },
			memberMenu: { menuActionController?.userControlMenu },
			messageReplyItems: { identifier, nickname, excerpt in
				menuActionController?.messageReplyItems(
					messageIdentifier: identifier,
					nickname: nickname,
					excerpt: excerpt
				) ?? []
			},
			privateReplyItem: { nickname, identifier, excerpt in
				menuActionController?.privateReplyItem(nickname: nickname, messageIdentifier: identifier, excerpt: excerpt)
			},
			requestXDCCPack: { session, pack, info in
				session.askXDCCBot(pack.bot, for: info ? .info(pack.pack) : .pack(pack.pack, filename: pack.filename))
			},
			prefillInput: { command, selection, conversation in
				guard let window = AppServices.delegate?.mainWindow else { return false }
				return prefillInput(of: window, with: command, selecting: selection, for: conversation)
			}
		)
	}

	static func prefillInput(
		of window: MainWindow,
		with command: String,
		selecting selection: NSRange?,
		for conversation: Conversation
	) -> Bool {
		guard window.selectedItem === conversation else { return false }
		window.prefillInput(command, selecting: selection)
		return true
	}
}
