// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

// MARK: - View controls and input

extension MainWindow {
	private enum TextZoomPolicy {
		static let step = 1.2
		static let allowedRange = SettingsKeys.MainWindow.textSizeMultiplierRange
	}

	func changeTextSize(_ bigger: Bool) {
		let next = bigger ? textSizeMultiplier * TextZoomPolicy.step : textSizeMultiplier / TextZoomPolicy.step
		guard TextZoomPolicy.allowedRange.contains(next) else { return }
		textSizeMultiplier = next
		for controller in allTranscriptControllers {
			controller.updateTextScale()
		}
	}

	/// Reset the model and every rendered transcript in one update, including
	/// valid restored scales that are not powers of the zoom step.
	func resetTextSize() {
		textSizeMultiplier = 1.0
		for controller in allTranscriptControllers {
			controller.updateTextScale()
		}
	}

	private var allTranscriptControllers: [TranscriptController] {
		transcriptControllers.allControllers
	}

	func markAllAsRead() {
		guard let chatSession else { return }
		let setUnreadMarker = SettingsKeys.Messages.autoAddUnreadMarker.value
		for session in chatSession.sessions {
			if setUnreadMarker {
				session.transcriptController?.mark()
			}
			for conversation in session.conversationList {
				if setUnreadMarker {
					conversation.transcriptController?.mark()
				}
				/* Other clients of the account hear only about a conversation
				 this reads: one with nothing unread has no news for them. */
				let hadUnreadLines = conversation.isUnread || conversation.nicknameHighlightCount > 0
				conversation.resetState()
				if hadUnreadLines {
					session.readMarkers.markConversation(asRead: conversation)
				}
			}
		}
		DockIcon.updateDockIcon()
		sidebarNeedsRefresh()
	}

	func reloadTheme() {
		for controller in allTranscriptControllers {
			controller.reloadTheme()
		}
	}

	func clearContents(of session: ServerSession) {
		session.resetState()
		session.transcriptController?.clear()
		sidebarNeedsRefresh()
	}

	func clearContents(of conversation: Conversation) {
		conversation.resetState()
		conversation.transcriptController?.clear()
		sidebarNeedsRefresh()
	}

	private func completeNickname(_ movingForward: Bool) {
		nicknameCompletionStatus.completeNickname(movingForward)
	}

	/// Answers whether the window acted on Tab; `false` leaves the key to the
	/// message field's own keyboard navigation.
	func tab(_: NSEvent) -> Bool {
		performTabKeyAction(movingForward: true)
	}

	func shiftTab(_: NSEvent) -> Bool {
		performTabKeyAction(movingForward: false)
	}

	private func performTabKeyAction(movingForward: Bool) -> Bool {
		switch SettingsKeys.Input.tabKeyAction.value {
		case .nicknameComplete:
			if inputTextField.commandDiscovery.isEditingCommand, inputTextField.acceptSlashCommand() {
				return true
			}
			completeNickname(movingForward)
		case .unreadConversation:
			navigateConversationEntries(movingForward, withNavigationType: .unread)
		case .none:
			// The window declines the key, and the field moves the keyboard on.
			return false
		}
		return true
	}

	func sendControlEnterMessageMaybe(_ event: NSEvent) {
		if SettingsKeys.Input.controlEnterSendsMessage.value {
			textEntered()
		} else {
			inputTextField.keyDownToSuper(event)
		}
	}

	func sendMessageAsAction(_: NSEvent) {
		if SettingsKeys.Input.commandReturnSendsAction.value {
			inputTextAsCommand(.privmsgAction)
		} else {
			textEntered()
		}
	}

	private func moveInputHistory(_ movingUp: Bool, checkScroller: Bool, event: NSEvent) {
		if checkScroller,
		   event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]),
		   inputTextField.moveSlashCommandSelection(forward: movingUp == false)
		{
			return
		}
		if checkScroller {
			let caret = inputTextField.caretLocation
			if caret != .onlyLine {
				let atTop = caret == .firstLine
				let atBottom = caret == .lastLine
				if (atTop && event.keyCode == KeyCode.downArrow.rawValue) ||
					(atBottom && event.keyCode == KeyCode.upArrow.rawValue) ||
					(atTop == false && atBottom == false)
				{
					inputTextField.keyDownToSuper(event)
					return
				}
			}
		}
		let value = inputTextField.attributedStringValue
		guard let newValue = movingUp ? inputHistory.up(value) : inputHistory.down(value) else { return }
		inputTextField.attributedStringValue = newValue
		inputTextField.focus()
		if movingUp == false {
			inputTextField.setSelectedRange(NSRange(location: 0, length: 0))
		}
	}

	func inputHistoryUp(_ event: NSEvent) {
		moveInputHistory(true, checkScroller: false, event: event)
	}

	func inputHistoryDown(_ event: NSEvent) {
		moveInputHistory(false, checkScroller: false, event: event)
	}

	func inputHistoryUpWithScrollCheck(_ event: NSEvent) {
		moveInputHistory(
			true,
			checkScroller: true,
			event: event
		)
	}

	func inputHistoryDownWithScrollCheck(_ event: NSEvent) {
		moveInputHistory(
			false,
			checkScroller: true,
			event: event
		)
	}

	func textFormattingForegroundColor(_: NSEvent) {
		guard formattingMenu.selectionTouchesSpoiler == false else { return }
		if formattingMenu.isSet(.foregroundColorSet) {
			formattingMenu.setEffect(.foregroundColorSet, enabled: false)
			return
		}
		popUpColorMenu(formattingMenu.foregroundColorMenu)
	}

	func textFormattingBackgroundColor(_: NSEvent) {
		guard formattingMenu.selectionTouchesSpoiler == false, formattingMenu.isSet(.foregroundColorSet) else { return }
		if formattingMenu.isSet(.backgroundColorSet) {
			formattingMenu.setEffect(.backgroundColorSet, enabled: false)
			return
		}
		popUpColorMenu(formattingMenu.backgroundColorMenu)
	}

	/// The colour the menu picks applies at the caret, so the menu opens there
	/// — in the field's own coordinates, which is what `popUp` expects.
	private func popUpColorMenu(_ menu: NSMenu) {
		menu.popUp(positioning: nil, at: inputTextField.selectedRect.origin, in: inputTextField)
	}

	func focusTranscript(_: NSEvent) {
		guard attachedSheet == nil, let view = selectedViewController?.backingView else { return }
		view.focusText()
	}

	func textEntered() {
		inputTextAsCommand(.privmsg)
	}

	/** Puts `command` in the message field for the reader to finish and send,
	 the way an editor opens in the conversation style.

	 A draft already in the field goes into input history first, as it would
	 if the reader had sent it, so nothing they typed is lost. `selection` is
	 what typing replaces; without one the caret goes to the end. */
	func prefillInput(_ command: String, selecting selection: NSRange?) {
		let draft = NSAttributedString(attributedString: inputTextField.attributedStringValue)
		if draft.length > 0, draft.string != command {
			inputHistory.add(draft)
		}
		nicknameCompletionStatus.clear()
		inputTextField.attributedStringValue = NSAttributedString(string: command)
		if isVisible == false || isKeyWindow == false {
			makeKeyAndOrderFront(nil)
		}
		inputTextField.focus()
		inputTextField.setSelectedRange(selection ?? NSRange(location: (command as NSString).length, length: 0))
	}

	private func inputTextAsCommand(_ command: RemoteCommand) {
		nicknameCompletionStatus.clear()
		/* NSTextView returns its live mutable text storage. Snapshot it before
		 clearing the editor, or the value handed to the session becomes empty too. */
		let value = NSAttributedString(attributedString: inputTextField.attributedStringValue)
		guard value.length > 0 else { return }
		inputTextField.attributedStringValue = NSAttributedString(string: "")
		/* Questions are answered here, from the keyboard, and never by
		 anything a session runs on its own. */
		if let command = PromptCommand(line: value.string) {
			let outcome = performPromptCommand(command)
			if outcome.keepsLineInHistory {
				inputHistory.add(value)
			}
			return
		}
		AppServices.promptRegistry.feedback = nil
		inputHistory.add(value)
		let isMessage = Self.isMessage(value.string)
		if isMessage {
			dismissNotices(in: selectedItem)
		}
		let reply = inputTextField.reply
		inputTextField.cancelReply()
		guard let destination = selectedItem, let session = destination.associatedSession else { return }
		/* A private reply from a channel goes to the member, tagged with the
		 channel, unless the line is a command. */
		if isMessage, case let .privately(recipient, messageIdentifier, _) = reply,
		   let channel = destination as? Conversation, channel.isChannel
		{
			session.replies.nextMessage = nil
			let text = value.string.hasPrefix("//") ? value.attributedSubstring(fromIndex: 1) : value
			session.sendPrivateReply(
				text,
				as: command,
				to: recipient,
				in: channel,
				replyIdentifier: session.isCapabilityEnabled(.messageTags) ? messageIdentifier : nil
			)
			return
		}
		if let messageIdentifier = reply?.messageIdentifier {
			session.replies.nextMessage = messageIdentifier
		}
		session.inputText(value, as: command, destination: destination)
	}

	/// Whether a line is something to say rather than a command. A second slash
	/// escapes the first.
	private static func isMessage(_ line: String) -> Bool {
		line.hasPrefix("/") == false || line.hasPrefix("//")
	}

	// MARK: - Replies left behind

	/// Puts a reply away with the item it was started in, and empties the field:
	/// what was meant for one person does not wait in another conversation.
	func stashReply(leaving item: ChatItem?) {
		guard let reply = inputTextField.reply else { return }
		if let item {
			replyDrafts.keep(reply, text: inputTextField.attributedStringValue, forItem: item.uniqueIdentifier)
		}
		inputTextField.cancelReply()
		inputTextField.stringValue = ""
	}

	/// Brings back the reply left in `item`. Text the reader carried in from
	/// another conversation gives way to it and stays reachable with Up.
	func restoreReply(entering item: ChatItem) {
		guard let draft = replyDrafts.take(forItem: item.uniqueIdentifier) else { return }
		inputHistory.add(NSAttributedString(attributedString: inputTextField.attributedStringValue))
		inputTextField.attributedStringValue = draft.text
		inputTextField.reply = draft.reply
	}
}
