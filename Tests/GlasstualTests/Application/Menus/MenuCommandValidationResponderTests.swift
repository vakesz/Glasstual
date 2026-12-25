// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@Suite("Menu commands that follow the responder")
@MainActor
struct MenuCommandValidationResponderTests {
	@Test("An empty pasteboard refuses the paste whatever has the keyboard")
	func emptyPasteboardRefusesPaste() {
		#expect(MenuResponderCommandPolicy.canPaste(
			pasteboard: [],
			fieldTakesFiles: true,
			responderIsEditableText: true,
			responderIsInInputBar: false,
			hasInputField: true
		) == false)
	}

	@Test("Files and images go to the message field, and only where it uploads them", arguments: [
		PasteboardKinds.files, .image, [.files, .image],
	])
	func filesGoToTheFieldOnly(kinds: PasteboardKinds) {
		func canPaste(fieldTakesFiles: Bool, editable: Bool, inInputBar: Bool, hasField: Bool = true) -> Bool {
			MenuResponderCommandPolicy.canPaste(
				pasteboard: kinds,
				fieldTakesFiles: fieldTakesFiles,
				responderIsEditableText: editable,
				responderIsInInputBar: inInputBar,
				hasInputField: hasField
			)
		}
		#expect(canPaste(fieldTakesFiles: true, editable: true, inInputBar: true))
		#expect(canPaste(fieldTakesFiles: true, editable: false, inInputBar: false))
		#expect(canPaste(fieldTakesFiles: false, editable: true, inInputBar: true) == false)
		// The sidebar's search field, or a sheet's.
		#expect(canPaste(fieldTakesFiles: true, editable: true, inInputBar: false) == false)
		#expect(canPaste(fieldTakesFiles: true, editable: false, inInputBar: false, hasField: false) == false)
	}

	/// Validation and the action read the same three inputs, so no combination
	/// of them may enable an item the action would do nothing for.
	@Test("Validation and the paste target never disagree")
	func validationMatchesThePasteTarget() {
		for editable in [true, false] {
			for inInputBar in [true, false] {
				for hasField in [true, false] {
					let target = MenuResponderCommandPolicy.pasteTarget(
						responderIsEditableText: editable,
						responderIsInInputBar: inInputBar,
						hasInputField: hasField
					)
					#expect(MenuResponderCommandPolicy.canPaste(
						pasteboard: .text,
						fieldTakesFiles: false,
						responderIsEditableText: editable,
						responderIsInInputBar: inInputBar,
						hasInputField: hasField
					) == (target != .none))
				}
			}
		}
	}

	/** The action side of the same rule: the responder holds the keyboard, the
	 input bar is served by its field, and the field is the fallback where there
	 is one. A window that is not the main one has none. */
	@Test(
		"Paste is delivered to the responder that holds the keyboard, or to the input field",
		arguments: [
			(true, false, true, MenuPasteTarget.firstResponder),
			(true, true, true, .inputField),
			(false, false, true, .inputField),
			(true, false, false, .firstResponder),
			(false, false, false, MenuPasteTarget.none),
		]
	)
	func pasteTargetFollowsTheResponder(
		isEditableText: Bool, isInInputBar: Bool, hasInputField: Bool, expected: MenuPasteTarget
	) {
		#expect(MenuResponderCommandPolicy.pasteTarget(
			responderIsEditableText: isEditableText,
			responderIsInInputBar: isInInputBar,
			hasInputField: hasInputField
		) == expected)
	}
}
