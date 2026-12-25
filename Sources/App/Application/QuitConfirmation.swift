// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** What the reader is asked before the application quits: whether to leave
 the open connections, and what to do with Server Properties edits nothing has
 saved. Each question returns its answer; acting on it is
 ``ApplicationTermination``'s. */
@MainActor
struct QuitConfirmation {
	let prompts: PromptRouter
	let serverProperties: ServerPropertiesWindows

	/// The question asked before quitting with connections open.
	static var quitRequest: AlertRequest {
		AlertRequest(
			title: PromptStrings.Application.quitTitle,
			body: PromptStrings.Application.quitBody,
			defaultButton: PromptStrings.Application.quitButtonTitle,
			alternateButton: PromptStrings.Action.cancel
		)
	}

	/// The question asked before quitting with several edited Server
	/// Properties windows.
	static var unsavedChangesReviewRequest: AlertRequest {
		AlertRequest(
			title: String(localized: .ServerProperties.unsavedChangesOnQuitTitle),
			body: String(localized: .ServerProperties.unsavedChangesOnQuitBody),
			defaultButton: String(localized: .ServerProperties.reviewChangesButton),
			alternateButton: PromptStrings.Action.cancel,
			otherButton: String(localized: .ServerProperties.discardChangesButton),
			style: .warning,
			allowsInline: false
		)
	}

	/** Whether to quit although connections are open.

	 The window comes forward first, because nobody can answer a sheet on a
	 window they cannot see, and an unanswered one holds up a logout. */
	func confirmsQuitting(in window: NSWindow?) async -> Bool {
		if let window {
			ApplicationForeground.bringForward(window)
		}
		return await prompts.ask(Self.quitRequest, on: .mainWindow).response == .default
	}

	/** Whether quitting may go on past the edits in `edited`, asked the way
	 quitting with unsaved documents is. One edited window asks its own Save,
	 Don't Save and Cancel question. Several ask first whether to review them,
	 cancel, or throw them all away; reviewing asks each window in turn. Cancel,
	 or a save that fails, answers no. */
	func resolvesUnsavedChanges(in edited: [ServerPropertiesEditor]) async -> Bool {
		let reviewsEach = edited.count == 1 ? true : await asksToReviewEach()
		return switch reviewsEach {
		case true?: await review(edited)
		case false?: true
		case nil: false
		}
	}

	/// The question several edited windows ask first: `true` to review each,
	/// `false` to throw all the edits away, `nil` to keep running.
	private func asksToReviewEach() async -> Bool? {
		switch await prompts.ask(Self.unsavedChangesReviewRequest, on: .mainWindow).response {
		case .default: true
		case .alternate: nil
		case .other: false
		}
	}

	/// Brings each edited window forward and asks it, stopping at the first
	/// one that is cancelled or fails to save.
	private func review(_ edited: [ServerPropertiesEditor]) async -> Bool {
		for editor in edited {
			serverProperties.bringForward(editor)
			guard await editor.reviewUnsavedChanges() else { return false }
		}
		return true
	}
}
