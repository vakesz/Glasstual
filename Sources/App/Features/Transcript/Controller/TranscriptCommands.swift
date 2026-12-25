// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions

/** What the transcript can be asked to do with what the reader pointed at: the
 context menu for a click, the link it opens, the message it deletes, and the
 commands a double click on a name, a channel or the topic bar raises.

 ``TranscriptContextMenu`` builds the menu. The commands themselves belong to
 the window's menu controller; this is the transcript's side of that seam, and
 ``TranscriptCommandSink`` is the seam itself — injected, so nothing here
 reaches the application delegate. */
@MainActor
final class TranscriptCommands {
	private let sink: TranscriptCommandSink
	private let settings: TranscriptSettingsStore
	private let prompts: any PromptPresenting
	private var openingLinkTask: Task<Void, Never>?
	private var deletingMessageTask: Task<Void, Never>?
	/* Held here because the items of an open menu hold them only weakly. */
	private lazy var imageActions = TranscriptImageActions { [weak self] in self?.openWebpage($0) }
	private lazy var contextMenu = TranscriptContextMenu(sink: sink, imageActions: imageActions) { [weak self] in
		self?.deleteMessage($0)
	}

	init(sink: TranscriptCommandSink, settings: TranscriptSettingsStore, prompts: any PromptPresenting) {
		self.sink = sink
		self.settings = settings
		self.prompts = prompts
	}

	isolated deinit {
		openingLinkTask?.cancel()
		deletingMessageTask?.cancel()
	}

	func contextMenu(for transcript: TranscriptView, defaultMenuItems: [NSMenuItem]) -> NSMenu {
		contextMenu.menu(for: transcript.takeContextMenuTarget(), in: transcript, defaultItems: defaultMenuItems)
	}

	/// A channel is joined and a nickname gets a conversation; a double click on
	/// anything else is the text view's own.
	func doubleClicked(_ subject: TranscriptContextTarget.Subject) {
		switch subject {
		case let .channel(name): sink.joinChannel(name)
		case let .nickname(name): sink.openConversation(name)
		case .fold, .image, .link, .text: break
		}
	}

	func topicBarDoubleClicked() {
		sink.modifyTopic()
	}

	/** Joins the reaction a chip in the transcript stands for, or takes the
	 reader's own back.

	 A chip is a reaction somebody already left. Where the reader is one of
	 them, clicking it means leaving again, as the chip's label says; otherwise
	 it means joining them, with the command the message's React menu sends. */
	func reactionChipClicked(_ reaction: TranscriptReactionTarget) {
		guard reaction.includesReader == false else {
			sink.withdrawReaction(reaction)
			return
		}
		sink.react(MessageMenuContext(
			messageIdentifier: reaction.messageIdentifier,
			nickname: nil,
			excerpt: nil
		).reacting(with: reaction.emoji))
	}

	/** Deletes a message the way the reader's Interaction setting asks: as a
	 command in the message field where the window can take one, and otherwise by
	 asking first. */
	func deleteMessage(_ request: TranscriptMessageDeletionRequest) {
		if case let .prefill(command, selection) = EditorRouting.route(
			.redact(messageID: request.messageIdentifier), style: SettingsKeys.Interaction.style.value
		), let conversation = request.conversation, sink.prefillInput(command, selection, conversation) {
			return
		}
		deletingMessageTask?.cancel()
		deletingMessageTask = Task { [prompts] in
			guard let session = request.session, let conversation = request.conversation,
			      let reason = await TranscriptMessageDeletion.confirm(in: conversation, on: session, through: prompts),
			      !Task.isCancelled, request.session === session, request.conversation === conversation
			else { return }
			session.redactMessage(
				withIdentifier: request.messageIdentifier,
				in: conversation,
				reason: reason
			)
		}
	}

	func openWebpage(_ url: URL) {
		var openInBackground = SettingsKeys.Messages.openBrowserInBackground.value
		if NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
			openInBackground.toggle()
		}
		let rules = settings.current.textRules.linkSchemes

		/* A link into this application comes back through the URL event, and
		 the link handler asks there before anything that needs asking. */
		if LinkSchemeRules.opensDirectly(url) || LinkSchemeRules.appSchemes.contains(url.scheme?.lowercased() ?? "") {
			OpenLink.open(url: url, inBackground: openInBackground, rules: rules)
			return
		}

		let request = Self.openLinkRequest(for: url)
		let scope = linkPromptScope
		openingLinkTask?.cancel()
		openingLinkTask = Task { [prompts] in
			let answer = await prompts.ask(request, about: scope)
			guard !Task.isCancelled, answer.response == .alternate else { return }
			OpenLink.open(url: url, inBackground: openInBackground, rules: rules)
		}
	}
}

extension TranscriptCommands {
	/// A link is clicked in the conversation the reader is looking at, so the
	/// question about it appears there.
	private var linkPromptScope: PromptScope {
		PromptScope(origin: .conversation)
	}

	static func openLinkRequest(for url: URL) -> AlertRequest {
		/* Handing an address to another application is the risky answer, so
		 Cancel is the one Return presses. The buttons name what they do, and
		 the address itself is the message: it is the one fact that decides
		 whether the reader wants this at all. A link into this application is
		 asked about every time: one answer for the scheme would also answer for
		 the links that open folders and connect. */
		AlertRequest(
			title: openLinkTitle(applicationName: NSWorkspace.shared.nameOfApplication(opening: url) ?? ""),
			body: url.absoluteString,
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: PromptStrings.Action.open,
			/* Escape, `/no` and a withdrawn question all mean Cancel. Unless it
				is named, the way out is the alternate button, which is Open. */
			cancelButton: .default,
			suppressionKey: LinkSchemeRules.appSchemes.contains(url.scheme?.lowercased() ?? "")
				? nil
				: TranscriptContextMenuSuppressionKey.openExternalURL(scheme: url.scheme),
			sensitivity: .security,
			keywords: [.default: .cancel, .alternate: .open]
		)
	}

	/** The question asked before a link is handed to another application.

	 macOS does not always name the application that would open an address, and
	 a name that is missing must not be quoted as an empty one. */
	static func openLinkTitle(applicationName: String) -> String {
		applicationName.isEmpty
			? String(localized: .Transcript.openLinkInUnknownApplication)
			: String(localized: .Transcript.openLinkInApplication(applicationName))
	}
}
