// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** Direct conversations that had messages while the session was away.

 A message from someone with no open conversation is in the server's history
 but nothing asks for it, because history is fetched per conversation. One
 `TARGETS` request after registration lists the conversations active since the
 session last saw a message, and the latest page of each new direct one is
 asked for. The page arrives as ordinary private messages, so the address
 book's ignore rules judge each sender by its real hostmask, and a conversation
 opens, unselected, only for messages that pass them. */
extension ServerSession {
	/// Whether the automatic sweep applies to this connection.
	var discoversMissedDirectMessages: Bool {
		environment.settings.requestChatHistory && environment.settings.discoverMissedDirectMessages
			&& isCapabilityEnabled(.chatHistory) && config.lastMessageServerTime > 0
			&& chatHistory.refusesTargets == false
			/* An unbound bouncer account connection lists networks, not
			 conversations; each network connection sweeps for itself. */
			&& (isCapabilityEnabled(.bouncerNetworks) == false || config.bouncerNetwork != nil)
	}

	/// Schedules the sweep shortly after registration, so the catch-ups the
	/// autojoin starts go out first.
	func scheduleChatHistoryTargetsSweep() {
		chatHistory.targetsSweepTimer?.stop()
		guard discoversMissedDirectMessages else { return }
		chatHistory.targetsSweepTimer = SessionTimer.once(after: 2) { [weak self] in
			guard let self, isLoggedIn, discoversMissedDirectMessages else { return }
			let since = Date(timeIntervalSince1970: config.lastMessageServerTime)
			requestChatHistoryTargets(since: since, reason: .automatic)
		}
	}

	/** Asks for the conversations active since `since`.

	 The bounds go newest first — BETWEEN semantics — so a server that cuts
	 the list at the limit keeps the most recently active. Both are moved
	 outwards a little for clock skew. */
	@discardableResult
	func requestChatHistoryTargets(since: Date, reason: PendingChatHistoryRequest.TargetsReason, limit requested: UInt? = nil) -> Bool {
		guard isLoggedIn, isCapabilityEnabled(.chatHistory) else { return false }
		let limit = ChatHistoryLimit.clamp(
			requested ?? ChatHistoryTargetsPolicy.requestLimit,
			serverMaximum: supportInfo.chatHistoryMaximumLines
		)
		return startChatHistoryRequest(PendingChatHistoryRequest(
			kind: .targets(
				reason,
				from: Date().addingTimeInterval(ChatHistoryTargetsPolicy.timestampFuzz),
				to: since.addingTimeInterval(-ChatHistoryTargetsPolicy.timestampFuzz),
				limit: limit
			),
			conversation: nil,
			connectionIdentifier: socket?.uniqueIdentifier
		))
	}

	/** A `draft/chathistory-targets` batch: the conversations it lists, opened
	 or listed as the sweep that asked for them wants. A batch nothing asked
	 for is dropped. */
	func receiveChatHistoryTargetsBatch(_ batch: MessageBatch, contents: MessageBatch) {
		defer { batchMessages.dequeueEntry(contents) }
		guard let pending = chatHistory.requests.takeRequest(answeredByBatch: batch.batchToken),
		      case let .targets(reason, _, _, _) = pending.kind, chatHistory.requests.remove(pending)
		else { return }
		pending.stopTimeout()

		let targets = contents.queuedMessages
			.filter { $0.remoteCommand == .chathistory && batchMessage(ofKind: .chatHistoryTargets, containing: $0) === batch }
			.compactMap { ChatHistoryTarget(parameters: $0.params) }
		let cap = switch reason {
		case .automatic: ChatHistoryTargetsPolicy.maximumDiscoveredConversations
		case let .command(limit): limit
		}
		let found = ChatHistoryTargetsPolicy.discovered(
			targets,
			isChannel: { [unowned self] in stringIsChannelName($0) },
			isSelf: { [unowned self] in nicknameIsMyself($0) },
			/* Only a rule written against the nickname can be judged from a name
				alone. Rules on the host are applied to the messages themselves. */
			isIgnored: { [unowned self] in findAddressBookEntry(forHostmask: "\($0)!*@*")?.ignorePrivateMessages == true },
			hasConversation: { [unowned self] in findConversation($0) != nil },
			cap: cap
		)
		for name in found.open {
			sendLatestChatHistory(to: name)
		}

		switch reason {
		case .automatic:
			if found.overflow.isEmpty == false {
				printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsOverflow(
					found.overflow.joined(separator: ", ")
				)))
			}
		case .command:
			printChatHistoryTargets(targets, opened: found.open.count)
		}
	}

	private func printChatHistoryTargets(_ targets: [ChatHistoryTarget], opened: Int) {
		guard targets.isEmpty == false else {
			printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsNone))
			return
		}
		for target in targets {
			printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsLine(
				target.name,
				target.latest.formatted(date: .abbreviated, time: .shortened)
			)))
		}
		if opened > 0 {
			printDebugInformation(toConsole: String(localized: .ChatHistory.chatHistoryTargetsOpened(opened)))
		}
	}
}
