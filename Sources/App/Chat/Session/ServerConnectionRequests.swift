// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Presents merge choices and cancels pending connection requests at termination.
@MainActor
enum ServerConnectionRequests {
	private static var pendingRequests: [UUID: Task<Void, Never>] = [:]

	static func cancelPendingRequests() {
		pendingRequests.values.forEach { $0.cancel() }
		pendingRequests.removeAll()
	}

	static func connect(to channel: SupportChannel) {
		connect(
			to: SupportChannel.serverInfo,
			channels: channel.rawValue,
			options: ServerConnectionOptions(
				connectWhenCreated: true,
				mergeConnectionIfPossible: true,
				selectFirstChannelAdded: true
			)
		)
	}

	static func connect(
		to serverInfo: String,
		channels: String?,
		options: ServerConnectionOptions
	) {
		guard let request = ServerConnectionRequest.parse(serverInfo, channels: channels, options: options) else {
			return
		}
		connect(using: request)
	}

	static func connect(using request: ServerConnectionRequest) {
		guard ChatServices.shared.applicationState?.applicationIsTerminating != true else { return }
		let identifier = UUID()
		pendingRequests[identifier] = Task {
			defer { pendingRequests.removeValue(forKey: identifier) }
			guard ChatServices.shared.applicationState?.applicationIsTerminating != true,
			      let chatSession = ChatServices.shared.chatSession else { return }
			await ServerConnectionResolution.resolve(
				using: request,
				sessions: { chatSession.sessions },
				confirmMerge: mergeChoice,
				createConnection: chatSession.createSession(for:)
			)
		}
	}

	/// The question asked when a link opens a conversation on a server the
	/// reader already has.
	static func mergeChoiceRequest(for request: ServerConnectionRequest, sessionName: String) -> AlertRequest {
		AlertRequest(
			title: PromptStrings.ConnectionLink.title(for: request),
			body: PromptStrings.ConnectionLink.existingConnectionBody(name: sessionName, for: request),
			defaultButton: PromptStrings.ConnectionLink.useExistingConnectionButtonTitle,
			alternateButton: PromptStrings.Action.cancel,
			otherButton: PromptStrings.ConnectionLink.createNewConnectionButtonTitle,
			style: .warning,
			keywords: [.default: .existing, .alternate: .cancel, .other: .new]
		)
	}

	private static func mergeChoice(
		_ session: ServerSession,
		request: ServerConnectionRequest
	) async -> ServerConnectionMergeChoice {
		/* Three buttons, because the question has three answers. Making
		 "Create New Connection" the Escape button meant dismissing the alert
		 connected somewhere the reader had not agreed to go. */
		guard let prompts = session.prompts else { return .cancel }
		let answer = await prompts.ask(
			mergeChoiceRequest(for: request, sessionName: session.name),
			about: session.promptScope(boundToConnection: false)
		)

		return switch answer.response {
		case .default: .useExisting
		case .other: .createNew
		case .alternate: .cancel
		}
	}
}
