// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os

private nonisolated let applicationLinkLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "ApplicationLink"
)

/** Follows the links the application owns, from wherever they come.

 Every `glasstual:` link passes through here: from another application through
 the URL event, from a transcript after `NSWorkspace` hands it back, and from
 Spotlight and Shortcuts. An action that reveals something on disk or connects
 to a server is therefore confirmed here, once, whatever opened it.

 So does every `irc:` link. One to a server the reader does not have is
 confirmed before the server is added and dialled. One to a server they do
 have goes on to ``ServerConnectionResolution``, which asks before it opens a
 conversation there. */
@MainActor
final class ApplicationLinkHandler {
	/// What a link does once it may run.
	typealias Performer = @MainActor (ApplicationLink.Action, URL) -> Void
	/// Where a connection request goes once it may be made.
	typealias Connector = @MainActor (ServerConnectionRequest) -> Void

	private let prompts: any PromptPresenting
	/// The servers the reader has, which a link may name.
	private let sessions: () -> [ServerSession]
	private let isTerminating: () -> Bool
	private let connect: Connector
	private let perform: Performer

	/// The confirmation on screen, if any. A newer link that needs one replaces
	/// it, so a burst of links from another application asks once.
	private var pendingConfirmation: Task<Void, Never>?

	init(
		prompts: any PromptPresenting,
		sessions: @escaping () -> [ServerSession],
		isTerminating: @escaping () -> Bool = { false },
		connect: @escaping Connector,
		perform: @escaping Performer
	) {
		self.prompts = prompts
		self.sessions = sessions
		self.isTerminating = isTerminating
		self.connect = connect
		self.perform = perform
	}

	/// Follows `location`. The task it returns, when there is one, is the
	/// confirmation the link waits on.
	@discardableResult
	func open(_ location: String) -> Task<Void, Never>? {
		guard isTerminating() == false else { return nil }
		switch ApplicationLink.parse(location) {
		case let .applicationAction(action, source):
			guard action.requiresConfirmation else {
				perform(action, source)
				return nil
			}
			return replacePendingConfirmation {
				await self.confirm(action, source: source)
			}
		case let .connect(link):
			let request = link.connectionRequest()
			let isKnown = sessions().contains { ServerConnectionResolution.canReuse($0, for: request) }
			guard isKnown == false || link.needsChannelKey else {
				connect(request)
				return nil
			}
			return replacePendingConfirmation {
				await self.confirm(link, isKnownServer: isKnown)
			}
		case nil:
			/* A link the application was handed and could not read. It is not
			 the reader's mistake to answer for, but dropping it without a
			 word leaves nothing to diagnose it with. */
			applicationLinkLogger.info("Ignoring a malformed application link")
		}
		return nil
	}

	/// Cancelling the task for a newer link withdraws its question.
	private func replacePendingConfirmation(
		with confirmation: @escaping @MainActor () async -> Void
	) -> Task<Void, Never> {
		pendingConfirmation?.cancel()
		let task = Task {
			guard !Task.isCancelled else { return }
			await confirmation()
		}
		pendingConfirmation = task
		return task
	}

	/** Asks with the question a transcript link gets, and performs `action`
	 only on Open. Cancel is the default answer, and there is no "do not ask
	 again" for these links.

	 A link from another application is about no conversation: the question
	 appears wherever the reader is, and Open has to be spelled out there. */
	private func confirm(_ action: ApplicationLink.Action, source: URL) async {
		let answer = await prompts.ask(TranscriptCommands.openLinkRequest(for: source), about: .application)
		guard !Task.isCancelled, answer.response == .alternate else { return }
		perform(action, source)
	}

	/** Asks whether to add the server, unless the reader has it, and then for
	 each secret the link says is needed. Cancelling any of them drops the link.

	 A server the reader has uses the password stored with it. */
	private func confirm(_ link: IRCLink, isKnownServer: Bool) async {
		let request = link.connectionRequest()
		if isKnownServer == false {
			let answer = await prompts.ask(Self.newServerRequest(for: request), about: .application)
			guard !Task.isCancelled, answer.response == .alternate else { return }
		}

		var channelKey: String?
		if link.needsChannelKey, let channel = request.channels.first {
			guard let key = await secret(Self.channelKeyRequest(channel: channel, serverAddress: link.host))
			else { return }
			channelKey = key
		}

		var serverPassword: String?
		if link.needsServerPassword, isKnownServer == false {
			guard let password = await secret(Self.serverPasswordRequest(serverAddress: link.host)) else { return }
			serverPassword = password
		}

		connect(link.connectionRequest(channelKey: channelKey, serverPassword: serverPassword))
	}

	/// What was typed into `request`'s field, or `nil` when it was cancelled.
	private func secret(_ request: AlertRequest) async -> String? {
		let answer = await prompts.ask(request, about: .application)
		guard !Task.isCancelled, answer.response == .default, let text = answer.text, text.isEmpty == false
		else { return nil }
		return text
	}

	/// Opens what a Spotlight result names: the identifier the index was given.
	func openIndexedItem(identifier: String) {
		guard let link = ApplicationLink.conversationLink(identifier: identifier) else { return }
		open(link)
	}

	/// What the running application does for each link, through the menu
	/// commands for the same things.
	static func performer(
		menu: @escaping () -> MenuActionController?,
		scripts: ScriptCatalogStore,
		connectionRequests: ServerConnectionRequests
	) -> Performer {
		{ action, source in
			let menu = menu()

			switch action {
			case .acknowledgements:
				menu?.openAcknowledgements(nil)
			case .applicationSupportFolder:
				reveal(ApplicationPaths.groupContainerApplicationSupportURL, with: menu)
			case .customScriptsFolder:
				reveal(scripts.customScriptsURL, with: menu)
			case .diagnosticReportsFolder:
				reveal(ApplicationPaths.userDiagnosticReportsURL, with: menu)
				reveal(ApplicationPaths.systemDiagnosticReportsURL, with: menu)
			case .goto:
				menu?.navigate(to: source)
			case .supportChannel:
				connectionRequests.connect(to: .help)
			case .testingChannel:
				connectionRequests.connect(to: .testing)
			case let .unknown(name):
				/* A link naming something this build does not have. Say which,
				 rather than dropping it silently. */
				applicationLinkLogger.info("Ignoring an unknown application link action: \(name, privacy: .public)")
			}
		}
	}

	private static func reveal(_ url: URL?, with menu: MenuActionController?) {
		guard let url else { return }
		menu?.revealInFinder(url)
	}
}

/// The questions an `irc:` link asks.
extension ApplicationLinkHandler {
	/// Asked before a server the reader does not have is added and dialled.
	static func newServerRequest(for request: ServerConnectionRequest) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.ConnectionLink.title(for: request),
			body: PromptStrings.ConnectionLink.newServerBody(for: request),
			defaultButton: PromptStrings.Action.cancel,
			alternateButton: PromptStrings.ConnectionLink.addAndConnectButtonTitle,
			cancelButton: .default,
			style: .warning,
			sensitivity: .security,
			keywords: [.default: .cancel, .alternate: .connect]
		)
	}

	static func channelKeyRequest(channel: String, serverAddress: String) -> AlertRequest {
		secretRequest(
			title: PromptStrings.ConnectionLink.channelKeyTitle(channel: channel),
			body: PromptStrings.ConnectionLink.channelKeyBody(serverAddress: serverAddress)
		)
	}

	static func serverPasswordRequest(serverAddress: String) -> AlertRequest {
		secretRequest(
			title: PromptStrings.ConnectionLink.serverPasswordTitle(serverAddress: serverAddress),
			body: PromptStrings.ConnectionLink.serverPasswordBody
		)
	}

	private static func secretRequest(title: String, body: String) -> AlertRequest {
		AlertRequest(
			title: title,
			body: body,
			defaultButton: PromptStrings.Action.continueAction,
			alternateButton: PromptStrings.Action.cancel,
			field: .secure(placeholder: title),
			keywords: [.default: .submit, .alternate: .cancel]
		)
	}
}
