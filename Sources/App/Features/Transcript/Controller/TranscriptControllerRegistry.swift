// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit

/** The window's transcript controllers, keyed by the identifier of the chat item each
 one draws.

 The controllers belong to the window that shows them, so the window keeps them
 here and the chat item holds only a weak `presentation` back-reference the
 registry installs. The IRC layer neither builds a transcript nor owns one. */
@MainActor
final class TranscriptControllerRegistry {
	private unowned let window: MainWindow
	private var controllers: [String: TranscriptController] = [:]
	private let dependencies: TranscriptDependencies
	/// Built once per window and handed to every controller: the transcript
	/// raises the window's commands without naming where they live.
	private let commands: TranscriptCommandSink

	init(window: MainWindow, dependencies: TranscriptDependencies, commands: TranscriptCommandSink) {
		self.window = window
		self.dependencies = dependencies
		self.commands = commands
	}

	var allControllers: [TranscriptController] {
		Array(controllers.values)
	}

	var count: Int {
		controllers.count
	}

	/// The controller drawing `item`, made on first use.
	@discardableResult
	func controller(for item: ChatItem) -> TranscriptController {
		if let controller = controllers[item.uniqueIdentifier] {
			return controller
		}
		let controller = TranscriptController(
			item: item, in: window, dependencies: dependencies, commands: commands
		)
		controllers[item.uniqueIdentifier] = controller
		item.presentation = controller
		return controller
	}

	func controller(withIdentifier identifier: String) -> TranscriptController? {
		controllers[identifier]
	}

	/// Makes the controllers for a session and every conversation it already has.
	func registerSidebar(of session: ServerSession) {
		controller(for: session)

		for conversation in session.conversationList {
			controller(for: conversation)
		}
	}

	/// Forgets the controller for `item`. The caller has already told the
	/// controller to tear itself down.
	func forget(_ item: ChatItem) {
		if item.presentation === controllers[item.uniqueIdentifier] {
			item.presentation = nil
		}

		controllers.removeValue(forKey: item.uniqueIdentifier)
	}

	/// Forgets a session and every conversation it has.
	func forgetSidebar(of session: ServerSession) {
		for conversation in session.conversationList {
			forget(conversation)
		}

		forget(session)
	}
}

extension ChatItem {
	/** The view this item is drawn into, if a window has made one. Features-only:
	 Chat code goes through the `ChatItemPresenting` port, never this downcast.

	 This reads the weak seam the registry installed rather than a property the
	 item owns, so it is `nil` for an item no window is showing — a session in a
	 test, or one whose registry entry has already been dropped. */
	var transcriptController: TranscriptController? {
		presentation as? TranscriptController
	}
}
