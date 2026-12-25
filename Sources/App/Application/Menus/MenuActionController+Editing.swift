// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2020 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

// MARK: - Editing commands

extension MenuActionController {
	/** Runs Edit ▸ Find on the transcript's own find bar.

	 Searching a document belongs inline above the text, where every macOS
	 document window puts it. ⌘G and ⇧⌘G are the find bar's next and previous. */
	@objc func showFindPrompt(_ sender: NSMenuItem?) {
		guard let sender, mainWindow.isKeyWindow else {
			return
		}

		let action: NSTextFinder.Action = switch sender.command {
		case .findNext: .nextMatch
		case .findPrevious: .previousMatch
		case .useSelectionForFind: .setSearchString
		default: .showFindInterface
		}
		context.selectedBackingView?.performFindAction(action)
	}

	/** Paste goes wherever the keyboard is.

	 A paste with nothing editable focused belongs in the message being written,
	 so the chat input is the main window's fallback.
	 `MenuResponderCommandPolicy` decides between the two, so the action and the
	 menu item's validation answer the same question. */
	@objc func paste(_ sender: Any?) {
		let responder = NSApp.keyWindow?.firstResponder
		let inputTextField = mainWindow.isKeyWindow ? mainWindow.inputTextField : nil

		switch MenuResponderCommandPolicy.pasteTarget(
			responderIsEditableText: (responder as? NSText)?.isEditable == true,
			responderIsInInputBar: context.responderBelongsToInputBar(responder),
			hasInputField: inputTextField != nil
		) {
		case .inputField:
			inputTextField?.focus()
			inputTextField?.paste(sender)
		case .firstResponder:
			forwardResponderAction(#selector(NSText.paste(_:)), sender: sender)
		case .none:
			break
		}
	}

	@objc func printTranscript(_ sender: Any?) {
		if mainWindow.isKeyWindow {
			context.selectedBackingView?.printContent()
			return
		}
		forwardResponderAction(#selector(NSView.printView(_:)), sender: sender)
	}

	private func forwardResponderAction(_ selector: Selector, sender: Any?) {
		guard let responder = NSApp.keyWindow?.firstResponder,
		      responder.responds(to: selector)
		else {
			return
		}
		_ = responder.perform(selector, with: sender)
	}
}
