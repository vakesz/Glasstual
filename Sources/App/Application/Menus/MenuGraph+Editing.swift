// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** Undo and redo are responder-chain actions AppKit answers without declaring
 them anywhere a `#selector` can name. Declaring them here keeps the two
 selectors checked against a signature instead of spelled as strings. */
@objc
protocol StandardEditingActions {
	func undo(_ sender: Any?)
	func redo(_ sender: Any?)
}

extension MenuGraph {
	static let editEntries: [Entry] = [
		.item(
			String(localized: .MainWindow.menuEditUndo),
			.undo,
			#selector(StandardEditingActions.undo(_:)),
			target: .responder,
			key: "z"
		),
		.item(
			String(localized: .MainWindow.menuEditRedo),
			.redo,
			#selector(StandardEditingActions.redo(_:)),
			target: .responder,
			key: "z",
			modifiers: [.command, .shift]
		),
		.separator(),
		.item(String(localized: .MainWindow.menuEditCut), .cut, #selector(NSText.cut(_:)), target: .responder, key: "x"),
		.item(String(localized: .MainWindow.menuEditCopy), .copy, #selector(NSText.copy(_:)), target: .responder, key: "c"),
		.item(String(localized: .MainWindow.menuEditPaste), .paste, #selector(MenuActionController.paste(_:)), key: "v"),
		.item(
			String(localized: .MainWindow.menuEditPasteAndMatchStyle),
			nil,
			#selector(NSTextView.pasteAsPlainText(_:)),
			target: .responder,
			key: "v",
			modifiers: [.command, .option, .shift]
		),
		.item(String(localized: .MainWindow.menuEditDelete), .delete, #selector(NSText.delete(_:)), target: .responder),
		.item(
			String(localized: .MainWindow.menuEditSelectAll),
			.selectAll,
			#selector(NSText.selectAll(_:)),
			target: .responder,
			key: "a"
		),
		.separator(),
		.item(String(localized: .MainWindow.menuEditFind), .find, children: [
			.item(
				String(localized: .MainWindow.menuEditFindText),
				.findText,
				#selector(MenuActionController.showFindPrompt(_:)),
				key: "f"
			),
			.item(
				String(localized: .MainWindow.menuEditFindNext),
				.findNext,
				#selector(MenuActionController.showFindPrompt(_:)),
				key: "g"
			),
			.item(
				String(localized: .MainWindow.menuEditFindPrevious),
				.findPrevious,
				#selector(MenuActionController.showFindPrompt(_:)),
				key: "g",
				modifiers: [.command, .shift]
			),
			.item(
				String(localized: .MainWindow.menuEditUseSelectionForFind),
				.useSelectionForFind,
				#selector(MenuActionController.showFindPrompt(_:)),
				key: "e"
			),
			.separator(),
			/* Shift-Command-F, the key Xcode and Finder use for searching beyond the
				document in front: Command-F stays the find bar of the open transcript. */
			.item(
				String(localized: .ScrollbackSearch.menuTitle),
				.findInAllConversations,
				#selector(MenuActionController.showScrollbackSearch(_:)),
				key: "f",
				modifiers: [.command, .shift]
			),
		]),
		/* The standard AppKit editing commands, with the selectors AppKit's own
			menu uses: every one of them is answered by whatever text view is first
			responder, so the responder chain — not this application — decides
			which are available and which are ticked. They carry no `MenuCommand`
			because nothing here looks them up or updates them. */
		.item(String(localized: .MainWindow.menuEditSpellingAndGrammar), children: [
			.text(String(localized: .MainWindow.menuEditShowSpellingAndGrammar), #selector(NSText.showGuessPanel(_:)), key: ":"),
			.text(String(localized: .MainWindow.menuEditCheckDocumentNow), #selector(NSText.checkSpelling(_:)), key: ";"),
			.separator(),
			.text(
				String(localized: .MainWindow.menuEditCheckSpellingWhileTyping),
				#selector(NSTextView.toggleContinuousSpellChecking(_:))
			),
			.text(
				String(localized: .MainWindow.menuEditCheckGrammarWithSpelling),
				#selector(NSTextView.toggleGrammarChecking(_:))
			),
			.text(
				String(localized: .MainWindow.menuEditCorrectSpellingAutomatically),
				#selector(NSTextView.toggleAutomaticSpellingCorrection(_:))
			),
		]),
		.item(String(localized: .MainWindow.menuEditSubstitutions), children: [
			.text(
				String(localized: .MainWindow.menuEditShowSubstitutions),
				#selector(NSTextView.orderFrontSubstitutionsPanel(_:))
			),
			.separator(),
			.text(String(localized: .MainWindow.menuEditSmartCopyPaste), #selector(NSTextView.toggleSmartInsertDelete(_:))),
			.text(String(localized: .MainWindow.menuEditSmartQuotes), #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))),
			.text(String(localized: .MainWindow.menuEditSmartDashes), #selector(NSTextView.toggleAutomaticDashSubstitution(_:))),
			.text(String(localized: .MainWindow.menuEditSmartLinks), #selector(NSTextView.toggleAutomaticLinkDetection(_:))),
			.text(String(localized: .MainWindow.menuEditDataDetectors), #selector(NSTextView.toggleAutomaticDataDetection(_:))),
			.text(String(localized: .MainWindow.menuEditTextReplacement), #selector(NSTextView.toggleAutomaticTextReplacement(_:))),
		]),
		.item(String(localized: .MainWindow.menuEditTransformations), children: [
			.text(String(localized: .MainWindow.menuEditMakeUpperCase), #selector(NSResponder.uppercaseWord(_:))),
			.text(String(localized: .MainWindow.menuEditMakeLowerCase), #selector(NSResponder.lowercaseWord(_:))),
			.text(String(localized: .MainWindow.menuEditCapitalize), #selector(NSResponder.capitalizeWord(_:))),
		]),
		.item(String(localized: .MainWindow.menuEditSpeech), children: [
			.text(String(localized: .MainWindow.menuEditStartSpeaking), #selector(NSTextView.startSpeaking(_:))),
			.text(String(localized: .MainWindow.menuEditStopSpeaking), #selector(NSTextView.stopSpeaking(_:))),
		]),
		/* No Emoji & Symbols and no Start Dictation: AppKit adds both to this
			menu as soon as the main menu is installed, unless
			`NSDisabledCharacterPaletteMenuItem` or `NSDisabledDictationMenuItem`
			turns them off, and neither key is in this app's Info.plist. */
	]
}

private extension MenuGraph.Entry {
	/// A standard text command, answered by the text view that has the keyboard.
	static func text(_ title: String, _ action: Selector, key: String = "") -> Self {
		.item(title, nil, action, target: .responder, key: key)
	}
}
