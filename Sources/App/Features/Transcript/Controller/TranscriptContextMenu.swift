// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import IRCProtocol

/** Builds the transcript's context menu for what the reader pointed at.

 The window's own menus come from ``TranscriptCommandSink``; the items added
 here are the ones only a transcript has. A menu item holds its target weakly,
 so whoever owns this object keeps it for as long as its menus can be used. */
@MainActor
final class TranscriptContextMenu: NSObject {
	private let sink: TranscriptCommandSink
	private let imageActions: TranscriptImageActions
	private let requestDeletion: (TranscriptMessageDeletionRequest) -> Void
	/// The picker behind the Share item of the menu that is open.
	private var sharingPicker: NSSharingServicePicker?

	private static let replyableLineKinds: Set<ChatLineKind> = [.privateMessage, .action, .notice]

	init(
		sink: TranscriptCommandSink,
		imageActions: TranscriptImageActions,
		requestDeletion: @escaping (TranscriptMessageDeletionRequest) -> Void
	) {
		self.sink = sink
		self.imageActions = imageActions
		self.requestDeletion = requestDeletion
		super.init()
	}

	func menu(for target: TranscriptContextTarget, in view: TranscriptView, defaultItems: [NSMenuItem]) -> NSMenu {
		let menu = NSMenu()
		for item in items(for: target, in: view, defaultItems: defaultItems) {
			// NSTextView may retain its native menu; its items cannot be reparented.
			if let copy = item.copy() as? NSMenuItem {
				// AppKit does not copy the associated nickname used by member commands.
				if let nickname = item.userInfoString {
					copy.setUserInfoString(nickname, recursively: true)
				}
				menu.addItem(copy)
			}
		}
		MenuPresentation.apply(to: menu)
		addShareItem(to: menu, selection: view.selection, subject: target.subject, defaultItems: defaultItems)
		return menu
	}

	private func items(
		for target: TranscriptContextTarget,
		in view: TranscriptView,
		defaultItems: [NSMenuItem]
	) -> [NSMenuItem] {
		switch target.subject {
		case let .fold(lineNumber):
			return view.foldMenuItems(for: lineNumber) + muteItems(for: target.line?.nickname)
		case let .image(image, address):
			return imageItems(for: TranscriptImageReference(image: image, address: address))
		case let .link(address):
			return linkItems(for: address)
		case let .channel(name):
			return copiedItems(from: sink.channelNameMenu(), userInfo: name)
		case let .nickname(name):
			/* The member commands need a conversation. A console has none, and a
			 name there keeps the text view's own Copy and Look Up. */
			if let conversation = view.viewController?.associatedConversation, conversation.isConsole == false {
				return copiedItems(from: sink.memberMenu(), userInfo: name) + messageItems(for: target.line, in: view)
			}
		case .text:
			break
		}
		return Self.readingItems(among: defaultItems)
			+ xdccItems(for: target.line?.xdccPack, session: view.viewController?.associatedSession)
			+ muteItems(for: target.line?.nickname)
			+ messageItems(for: target.line, in: view)
	}

	/** The text view's own items without the ones that edit, such as Paste, Font
	 and Spelling. The transcript is only read, and they push the commands for
	 the message down. */
	private static func readingItems(among items: [NSMenuItem]) -> [NSMenuItem] {
		var kept: [NSMenuItem] = []
		for item in items where edits(item) == false {
			if item.isSeparatorItem, kept.last?.isSeparatorItem ?? true {
				continue
			}
			kept.append(item)
		}
		return kept
	}

	private static func edits(_ item: NSMenuItem) -> Bool {
		if let action = item.action, editingActions.contains(action) {
			return true
		}
		return item.submenu?.items.contains(where: edits) ?? false
	}

	private static let editingActions: Set<Selector> = [
		#selector(NSText.cut(_:)), #selector(NSText.paste(_:)), #selector(NSTextView.pasteAsPlainText(_:)),
		#selector(NSTextView.pasteAsRichText(_:)), #selector(NSText.delete(_:)),
		#selector(NSFontManager.orderFrontFontPanel(_:)), #selector(NSFontManager.addFontTrait(_:)),
		#selector(NSText.showGuessPanel(_:)), #selector(NSText.checkSpelling(_:)),
		#selector(NSTextView.orderFrontSubstitutionsPanel(_:)),
	]

	/** The system Share menu for the selected text.

	 The standard item lists the services the system offers for it. A picker
	 whose item is copied into a menu loses its services, so the item is added
	 after the copy, and the picker is held for as long as the menu can be
	 used. NSTextView's own menu can already carry a Share item, and a second
	 one would only repeat it. */
	private func addShareItem(
		to menu: NSMenu,
		selection: String?,
		subject: TranscriptContextTarget.Subject,
		defaultItems: [NSMenuItem]
	) {
		guard let selection, selection.isEmpty == false else { return }
		if case .image = subject {
			return
		}
		let picker = NSSharingServicePicker(items: [selection])
		let shareItem = picker.standardShareMenuItem
		guard defaultItems.contains(where: { $0.title == shareItem.title }) == false else { return }
		sharingPicker = picker
		if menu.items.last?.isSeparatorItem == false {
			menu.addItem(.separator())
		}
		menu.addItem(shareItem)
	}

	/// An item one of this menu's own actions answers.
	private func item(
		title: String,
		symbol: String,
		action: Selector,
		object: Any,
		target: AnyObject? = nil
	) -> NSMenuItem {
		let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
		item.target = target ?? self
		item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
		item.representedObject = object
		return item
	}

	private func copiedItems(from menu: NSMenu?, userInfo: String) -> [NSMenuItem] {
		menu?.items.compactMap { item in
			guard let copy = item.copy() as? NSMenuItem else { return nil }
			copy.setUserInfoString(userInfo, recursively: true)
			return copy
		} ?? []
	}

	private func muteItems(for nickname: String?) -> [NSMenuItem] {
		guard let nickname else { return [] }
		let items = copiedItems(from: sink.memberMenu(), userInfo: nickname)
			.filter { $0.command == .muteUser || $0.command == .unmuteUser }
		return items.isEmpty ? [] : [.separator()] + items
	}

	private func linkItems(for address: String) -> [NSMenuItem] {
		var items = copiedItems(from: sink.linkMenu(), userInfo: address)
		items.append(.separator())
		if let url = URL(string: address) {
			items.append(MenuPresentation.shareMenuItem(for: [url]))
		}
		return items
	}

	/** What an inline image offers on a right click.

	 An image drawn into the transcript is otherwise unreachable: it is not a
	 link the reader can copy and not text they can select, so copying it,
	 keeping it and following it back to where it came from all have to be
	 offered here. */
	private func imageItems(for reference: TranscriptImageReference) -> [NSMenuItem] {
		func imageItem(_ title: String, _ symbol: String, _ action: Selector) -> NSMenuItem {
			item(title: title, symbol: symbol, action: action, object: reference, target: imageActions)
		}
		var items = [
			imageItem(
				String(localized: .Transcript.copyImage), "doc.on.doc", #selector(TranscriptImageActions.copyImage(_:))
			),
			imageItem(
				String(localized: .Transcript.saveImage), "square.and.arrow.down", #selector(TranscriptImageActions.saveImage(_:))
			),
		]
		if URL(string: reference.address) != nil {
			items.append(.separator())
			items.append(imageItem(
				String(localized: .Transcript.openImageLink), "safari", #selector(TranscriptImageActions.openImageLink(_:))
			))
		}
		return items
	}

	/** Requesting the pack a bot's line offers, or asking about it.

	 Offered only while the transcript's own connection is logged in, and the
	 request goes to that connection: the title names the exact pack and bot,
	 so choosing it is the confirmation. */
	func xdccItems(for pack: XDCCPackReference?, session: ServerSession?) -> [NSMenuItem] {
		guard let pack, let session, session.isLoggedIn else { return [] }
		return [
			.separator(),
			item(
				title: String(localized: .Transcript.requestPackFromBot(String(pack.pack), pack.bot)),
				symbol: "arrow.down.circle",
				action: #selector(requestXDCCPack(_:)),
				object: XDCCPackMenuRequest(pack: pack, wantsInfo: false, session: session)
			),
			item(
				title: String(localized: .Transcript.getPackInfo),
				symbol: "info.circle",
				action: #selector(requestXDCCPack(_:)),
				object: XDCCPackMenuRequest(pack: pack, wantsInfo: true, session: session)
			),
		]
	}

	/** AppKit invokes a menu item by selector, which is a runtime boundary. */
	@objc private func requestXDCCPack(_ sender: Any?) {
		guard let request = (sender as? NSMenuItem)?.representedObject as? XDCCPackMenuRequest,
		      let session = request.session
		else { return }
		sink.requestXDCCPack(session, request.pack, request.wantsInfo)
	}
}

// MARK: - Items for a message

extension TranscriptContextMenu {
	private func messageItems(for line: TranscriptContextTarget.Line?, in view: TranscriptView) -> [NSMenuItem] {
		guard let line else { return [] }
		let replies = privateReplyItems(for: line, in: view) + originalMessageItems(for: line, in: view)
		guard let messageIdentifier = line.messageIdentifier, isReplyable(line),
		      let conversation = view.viewController?.associatedConversation, conversation.isConsole == false
		else {
			return replies.isEmpty ? [] : [.separator()] + replies
		}
		let items = sink.messageReplyItems(messageIdentifier, line.nickname, line.excerpt) + replies
		let deletion = deletionItems(
			forMessage: messageIdentifier, by: line.nickname, in: conversation, on: view.viewController?.associatedSession
		)
		return items.isEmpty && deletion.isEmpty == false ? [.separator()] + deletion : items + deletion
	}

	private func isReplyable(_ line: TranscriptContextTarget.Line) -> Bool {
		line.kind.map(Self.replyableLineKinds.contains) ?? false
	}

	/// "Show Original Message" for a line that replies to another.
	private func originalMessageItems(
		for line: TranscriptContextTarget.Line,
		in view: TranscriptView
	) -> [NSMenuItem] {
		guard let identifier = view.replyToMessageIdentifier(forLineNumber: line.number),
		      identifier.isEmpty == false, let controller = view.viewController
		else { return [] }
		let showOriginal = item(
			title: String(localized: .Transcript.showOriginalMessage),
			symbol: "arrow.turn.up.left",
			action: #selector(showOriginalMessage(_:)),
			object: TranscriptOriginalMessageRequest(identifier: identifier, controller: controller)
		)
		showOriginal.command = .transcriptShowOriginalMessage
		return [showOriginal]
	}

	@objc private func showOriginalMessage(_ sender: Any?) {
		guard let request = (sender as? NSMenuItem)?.representedObject as? TranscriptOriginalMessageRequest else { return }
		request.controller?.showOriginalMessage(identifier: request.identifier)
	}

	/// "Reply Privately" for a channel line written by another member.
	private func privateReplyItems(for line: TranscriptContextTarget.Line, in view: TranscriptView) -> [NSMenuItem] {
		guard isReplyable(line), let nickname = line.nickname,
		      let conversation = view.viewController?.associatedConversation, conversation.isChannel,
		      let session = view.viewController?.associatedSession, session.nicknameIsMyself(nickname) == false,
		      let item = sink.privateReplyItem(nickname, line.messageIdentifier, line.excerpt)
		else { return [] }
		return [item]
	}

	private func deletionItems(
		forMessage messageIdentifier: String,
		by nickname: String?,
		in conversation: Conversation,
		on session: ServerSession?
	) -> [NSMenuItem] {
		guard let session,
		      TranscriptMessageDeletion.isOffered(forMessageBy: nickname, in: conversation, on: session)
		else { return [] }
		return [item(
			title: String(localized: .Transcript.menuDeleteMessage),
			symbol: "trash",
			action: #selector(deleteMessage(_:)),
			object: TranscriptMessageDeletionRequest(
				messageIdentifier: messageIdentifier, conversation: conversation, session: session
			)
		)]
	}

	@objc private func deleteMessage(_ sender: Any?) {
		guard let request = (sender as? NSMenuItem)?.representedObject as? TranscriptMessageDeletionRequest else { return }
		requestDeletion(request)
	}
}

/// What an XDCC menu item asks, carried on the item to its action.
final class XDCCPackMenuRequest: NSObject {
	let pack: XDCCPackReference
	let wantsInfo: Bool
	weak var session: ServerSession?

	init(pack: XDCCPackReference, wantsInfo: Bool, session: ServerSession) {
		self.pack = pack
		self.wantsInfo = wantsInfo
		self.session = session
	}
}
