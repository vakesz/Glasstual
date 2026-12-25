// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

// MARK: - Messaging, looking up and ignoring members

/* The items these answer are only ever menu items, so the sender is one: what a
 command is aimed at comes off the item, and `MenuContextResolver` turns it into
 the connection, the conversation and the nicknames the command applies to. */

extension MenuActionController {
	@objc func memberMute(_ sender: NSMenuItem?) {
		setMemberMuted(true, sender: sender)
	}

	@objc func memberUnmute(_ sender: NSMenuItem?) {
		setMemberMuted(false, sender: sender)
	}

	@objc func memberAddIgnore(_ sender: NSMenuItem?) {
		performIgnore(sender: sender, remove: false)
	}

	@objc func memberRemoveIgnore(_ sender: NSMenuItem?) {
		performIgnore(sender: sender, remove: true)
	}

	@objc func memberModifyIgnore(_ sender: NSMenuItem?) {
		modifyIgnore(sender: sender)
	}

	@objc func memberSendWhois(_ sender: NSMenuItem?) {
		performForNicknames(sender: sender) { $0.sendWhois($1) }
	}

	@objc func memberStartDirectConversation(_ sender: NSMenuItem?) {
		startDirectConversation(sender: sender)
	}

	/// Starts a private reply to one member from the channel, tagged with it.
	@objc func memberMessagePrivatelyInChannel(_ sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender), target.conversation.isChannel,
		      target.nicknames.count == 1, let nickname = target.nicknames.first,
		      target.session.canSendChannelContext
		else { return }
		context.deselectMembers(for: sender)
		mainWindow.select(target.conversation)
		mainWindow.inputTextField?.beginPrivateReply(to: nickname, messageIdentifier: nil, excerpt: nil)
	}

	@objc func memberChangeColor(_ sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender),
		      let nickname = target.nicknames.first
		else { return }

		showNicknameColorSheet(for: nickname)
	}

	@objc func memberSendCTCPPing(_ sender: NSMenuItem?) {
		performForNicknames(sender: sender) { $0.sendCTCPPing($1) }
	}

	@objc func memberSendCTCPFinger(_ sender: NSMenuItem?) {
		performCTCP("FINGER", sender: sender)
	}

	@objc func memberSendCTCPTime(_ sender: NSMenuItem?) {
		performCTCP("TIME", sender: sender)
	}

	@objc func memberSendCTCPVersion(_ sender: NSMenuItem?) {
		performCTCP("VERSION", sender: sender)
	}

	@objc func memberSendCTCPUserinfo(_ sender: NSMenuItem?) {
		performCTCP("USERINFO", sender: sender)
	}

	@objc func memberSendCTCPClientInfo(_ sender: NSMenuItem?) {
		performCTCP("CLIENTINFO", sender: sender)
	}

	@objc func memberSendFileRequest(_ sender: NSMenuItem?) {
		showFilePicker(sender: sender)
	}

	/// Send File over TLS, whatever the setting for offers says.
	@objc func memberSendFileSecurelyRequest(_ sender: NSMenuItem?) {
		showFilePicker(sender: sender, secure: true)
	}

	/// The member list's own double click. It carries no menu item, so the
	/// command applies to the row the list just recorded.
	func memberInMemberListDoubleClicked() {
		guard mainWindow.memberList.primaryInteractedMember != nil else { return }
		performDoubleClick(sender: nil)
	}

	/// The same, for a nickname double-clicked in the transcript: the name is
	/// already in `pointedNickname`.
	func memberInTranscriptDoubleClicked() {
		performDoubleClick(sender: nil)
	}

	/// Puts the nicknames into the message field at the insertion point, or in
	/// place of the text selected there.
	func insertNicknames(sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender),
		      target.nicknames.isEmpty == false
		else { return }
		context.deselectMembers(for: sender)
		guard let textView = mainWindow.inputTextField else { return }
		Self.insert(target.nicknames, into: textView)
	}

	static func insert(_ nicknames: [String], into textView: InputField) {
		let selectedRange = textView.selectedRange
		var insertion = ""
		if selectedRange.location > 0 {
			/* selectedRange is measured in UTF-16 code units, so it is read
			 back through NSString: a String index counts Characters and lands
			 on another one as soon as the field holds an emoji. */
			let text = textView.stringValue as NSString
			let previous = text.character(at: selectedRange.location - 1)
			/* A surrogate half is never whitespace, so nil reads as false. */
			let isWhitespace = Unicode.Scalar(previous).map { scalar in
				CharacterSet.whitespacesAndNewlines.contains(scalar)
			} ?? false
			if isWhitespace == false {
				insertion.append(" ")
			}
		}
		insertion += nicknames.joined(separator: ", ")
		insertion += SettingsKeys.Input.tabCompletionSuffix.storedValue ?? ""
		/* Through the editing pair, so the bar resizes, the placeholder hides,
		 the typing state is sent and the insertion is undoable. */
		guard textView.shouldChangeText(in: selectedRange, replacementString: insertion) else { return }
		textView.replaceCharacters(in: selectedRange, with: insertion)
		/* The inserted text is what has to be recoloured. The selected range
		 describes text that is gone and may reach past the end of the field. */
		textView.resetFontColor(in: NSRange(location: selectedRange.location, length: insertion.utf16.count))
		textView.didChangeText()
		textView.focus()
	}
}

private extension MenuActionController {
	func setMemberMuted(_ muted: Bool, sender: NSMenuItem?) {
		guard let target = context.muteTarget(for: sender) else { return }
		context.deselectMembers(for: sender)
		target.session.setUserMuted(muted, nickname: target.nickname)
	}

	func performIgnore(sender: NSMenuItem?, remove: Bool) {
		guard let target = context.commandTarget(for: sender),
		      let nickname = target.nicknames.first
		else { return }
		context.deselectMembers(for: sender)
		let command = remove ? MemberModerationCommand.unignore(nickname) : MemberModerationCommand.ignore(nickname)
		target.session.sendCommand(command, completeTarget: true, target: target.conversation.name)
	}

	func modifyIgnore(sender: NSMenuItem?) {
		guard let session = context.selectedSession else { return }
		let selectedMembers = context.selectedMembers(for: sender)
		context.deselectMembers(for: sender)
		guard selectedMembers.count == 1,
		      let hostmask = selectedMembers.first?.user.hostmask
		else { return }
		let ignores = session.findIgnores(forHostmask: hostmask)
		if ignores.count == 1 {
			sheets.presentServerProperties(for: session, at: .editIgnoreEntry(ignores[0]))
		} else {
			sheets.presentServerProperties(for: session, at: .addressBook)
		}
	}

	func performDoubleClick(sender: NSMenuItem?) {
		switch SettingsKeys.Input.userDoubleClickAction.value {
		case .whois:
			performForNicknames(sender: sender) { $0.sendWhois($1) }
		case .startDirectConversation:
			startDirectConversation(sender: sender)
		case .insertTextField:
			insertNicknames(sender: sender)
		@unknown default:
			break
		}
	}

	func performForNicknames(sender: NSMenuItem?, action: (ServerSession, String) -> Void) {
		guard let target = context.commandTarget(for: sender) else { return }
		for nickname in target.nicknames {
			action(target.session, nickname)
		}
		context.deselectMembers(for: sender)
	}

	func startDirectConversation(sender: NSMenuItem?) {
		guard let target = context.commandTarget(for: sender) else { return }
		for nickname in target.nicknames {
			guard let direct = target.session.findConversationOrCreate(nickname, isDirect: true) else { continue }
			mainWindow.select(direct)
		}
		context.deselectMembers(for: sender)
	}

	func performCTCP(_ command: String, sender: NSMenuItem?) {
		performForNicknames(sender: sender) { $0.sendCTCPQuery($1, command: command, text: nil) }
	}

	func showFilePicker(sender: NSMenuItem?, secure: Bool = false) {
		guard let target = context.commandTarget(for: sender), target.session.isLoggedIn,
		      target.nicknames.isEmpty == false
		else { return }
		context.deselectMembers(for: sender)
		let session = target.session
		let nicknames = target.nicknames
		let fileTransfers = services.fileTransfers
		mainWindow.sheetModel.chooseTransferFiles { urls in
			guard session.isLoggedIn else { return }
			for nickname in nicknames {
				for url in urls {
					fileTransfers.offerSender(
						for: session,
						nickname: nickname,
						path: url.path,
						autoOpen: true,
						accessURL: url,
						secure: secure || session.environment.settings.fileTransferOffersAreSecure
					)
				}
			}
		}
	}
}
