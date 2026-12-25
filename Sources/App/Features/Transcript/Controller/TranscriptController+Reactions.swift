// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

extension TranscriptController {
	func noteReaction(
		_ wireEmoji: String,
		fromNickname nickname: String,
		toMessageIdentifier messageIdentifier: String
	) {
		guard redactions.contains(messageIdentifier) == false,
		      holdsMessage(withIdentifier: messageIdentifier),
		      reactions.record(
		      	wireEmoji, from: nickname, forMessage: messageIdentifier, caseMapping: nicknameCaseMapping
		      ) != nil
		else {
			return
		}
		redrawReactions(toMessageIdentifier: messageIdentifier)
	}

	func noteReactionWithdrawal(
		_ wireEmoji: String,
		fromNickname nickname: String,
		toMessageIdentifier messageIdentifier: String
	) {
		guard redactions.contains(messageIdentifier) == false,
		      holdsMessage(withIdentifier: messageIdentifier),
		      reactions.withdraw(
		      	wireEmoji, from: nickname, forMessage: messageIdentifier, caseMapping: nicknameCaseMapping
		      ) != nil
		else {
			return
		}
		redrawReactions(toMessageIdentifier: messageIdentifier)
	}

	/// The reactions the reader has left on a message, in the order its chips are drawn.
	func ownReactions(toMessage messageIdentifier: String) -> [String] {
		guard let session = associatedSession,
		      let current = reactions.reactions(forMessage: messageIdentifier)
		else { return [] }
		return current.filter { $0.value.contains(where: session.nicknameIsMyself) }.keys.sorted()
	}

	/// How the server compares the nicknames that react.
	var nicknameCaseMapping: ISupportCaseMapping {
		associatedSession?.supportInfo.caseMapping ?? .rfc1459
	}

	private func redrawReactions(toMessageIdentifier messageIdentifier: String) {
		/* A view that is still replaying history has not drawn the line yet; the
		 reactions are handed to it when the replay finishes. */
		guard transcriptProjection.phase == .active else {
			return
		}
		/* The ledger is read when the row is redrawn: the row can have added
		 what its stored line carried since this was queued. */
		enqueueMainActorWork { [weak self] in
			guard let self, let current = reactions.reactions(forMessage: messageIdentifier) else { return }
			backingView?.updateReactions(current, messageIdentifier: messageIdentifier)
		}
	}

	/** Whether a reaction to `identifier` has a row to be drawn on, now or once
	 what is on its way arrives: a row the view shows or the projection keeps,
	 a printed line still rendering, or a replay that is still loading. */
	private func holdsMessage(withIdentifier identifier: String) -> Bool {
		transcriptProjection.phase != .active
			|| backingView?.containsMessageIdentifier(identifier) == true
			|| transcriptProjection.containsMessage(withIdentifier: identifier)
			|| awaitingRender.lines.contains { MessageIdentifierKey.equal($0.messageIdentifier, identifier) }
	}

	/// The view trimmed the last rows of these messages.
	func transcriptDidRetireMessages(_ identifiers: [String]) {
		forgetReactions(for: identifiers)
	}

	func forgetRetiredProjectionMessages() {
		forgetReactions(for: transcriptProjection.takeRetiredMessageIdentifiers())
	}

	func forgetReactions(for identifiers: [String]) {
		reactions.forget(identifiers) { [self] identifier in
			backingView?.containsMessageIdentifier(identifier) == true
				|| transcriptProjection.containsMessage(withIdentifier: identifier)
		}
	}
}
