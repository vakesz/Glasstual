// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import IRCProtocol

extension TranscriptController {
	/** A reaction was added or taken back.

	 The stored line takes it whether or not the message is on screen, so it is
	 still there after a relaunch; the ledger only where there is a row to draw
	 it on. */
	func noteReaction(_ update: ReactionUpdate, toMessageIdentifier messageIdentifier: String) {
		guard !terminating, redactions.contains(messageIdentifier) == false else { return }
		store(update, toMessageIdentifier: messageIdentifier)
		guard holdsMessage(withIdentifier: messageIdentifier),
		      reactions.apply(update, toMessage: messageIdentifier) != nil
		else {
			return
		}
		redrawReactions(toMessageIdentifier: messageIdentifier)
	}

	/// The messages on screen follow the new name, and so do their stored
	/// lines. Older ones keep the name the person had.
	func noteReactorRenamed(_ update: ReactionUpdate) {
		guard !terminating else { return }
		for messageIdentifier in reactions.rename(update) {
			store(update, toMessageIdentifier: messageIdentifier)
			redrawReactions(toMessageIdentifier: messageIdentifier)
		}
	}

	private func store(_ update: ReactionUpdate, toMessageIdentifier messageIdentifier: String) {
		guard let associatedItem else { return }
		scrollback.updateReactions(update, toMessage: messageIdentifier, inView: associatedItem.uniqueIdentifier)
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
	 a printed line still rendering, or a replay that is still loading. A
	 transcript nobody has opened reads its history back with the reactions
	 already on it. */
	private func holdsMessage(withIdentifier identifier: String) -> Bool {
		transcriptProjection.phase == .loading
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

	/// Drops the reactions taken in while a replay loaded whose messages it did
	/// not bring. A line still rendering keeps its own.
	func forgetReactionsWithoutRows() {
		let rendering = Set(awaitingRender.lines.compactMap { $0.messageIdentifier.map { MessageIdentifierKey($0) } })
		forgetReactions(for: reactions.all.keys.filter { rendering.contains($0) == false }.map(\.rawValue))
	}

	func forgetReactions(for identifiers: [String]) {
		reactions.forget(identifiers) { [self] identifier in
			backingView?.containsMessageIdentifier(identifier) == true
				|| transcriptProjection.containsMessage(withIdentifier: identifier)
		}
	}
}
