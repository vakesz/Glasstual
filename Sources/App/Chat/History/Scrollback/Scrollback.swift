// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import IRCProtocol

/** The main-actor facade for scrollback history.

 What the process knows about the lines already stored lives in ``duplicates``,
 and the two-phase save termination performs in ``ScrollbackTermination``; this
 type owns neither, it only drives them. Storage work goes to
 ``ScrollbackSession``, which runs it in the order it was asked for. */
@MainActor
final class Scrollback {
	/// What every view has stored, as far as this process knows. Read
	/// synchronously by the IRC layer when it decides whether a replayed history
	/// line is one it already has.
	let duplicates: ScrollbackDuplicateIndex
	private let session: ScrollbackSession
	/// What the recovery banner shows about the database itself.
	let recovery: ScrollbackStorageRecovery

	private let termination = ScrollbackTermination()
	private let notifications = NotificationSubscriptions()

	/** Keeps history in the database at `location`, which is opened when the
	 first change or fetch needs it. The session reports what the store does on
	 its own, a trim or a failed save, to this history's index and banner. */
	convenience init(location: ScrollbackLocation?) {
		let duplicates = ScrollbackDuplicateIndex()
		let recovery = ScrollbackStorageRecovery()
		self.init(
			session: ScrollbackSession(location: location, duplicates: duplicates, recovery: recovery),
			duplicates: duplicates,
			recovery: recovery
		)
	}

	init(
		session: ScrollbackSession,
		duplicates: ScrollbackDuplicateIndex = ScrollbackDuplicateIndex(),
		recovery: ScrollbackStorageRecovery = ScrollbackStorageRecovery()
	) {
		self.session = session
		self.duplicates = duplicates
		self.recovery = recovery

		/* The stored-line ceiling is this type's, so it answers the setting
		 itself. Nothing is missed while no scrollback exists yet: the session
		 reads the ceiling again whenever it opens the database. */
		notifications.observeSynchronously(SettingsReloadRequest.self) { [weak self] request in
			guard request.action.contains(.scrollbackSaveLimit) else { return }
			self?.resetMaximumLineCount()
		}
	}

	// MARK: - Process life cycle

	func resetMaximumLineCount() {
		session.enqueueMaximumLineCountUpdate()
	}

	func prepareForApplicationTermination(
		completionBlock: (@MainActor @Sendable () -> Void)? = nil
	) {
		guard termination.addCompletion(completionBlock) else { return }
		termination.save { [self] in
			await session.drain()
			if case let .failed(reason) = await session.prepareForTermination() {
				recovery.storageFailure = reason
				return
			}
			termination.complete()
		}
	}

	// MARK: - Writing

	/** Queues an archived line for storage.

	 The entry is the line archived for its view, which a caller that renders
	 off the main actor has already done there. The line is indexed now rather
	 than once the store accepts it: the next line from the same burst is
	 checked against the index in the same turn, before any write could have
	 finished. A write that fails withdraws what it added. */
	func writeNewEntry(_ entry: ScrollbackEntry, for chatLine: ChatLine) {
		let viewIdentifier = entry.viewIdentifier
		let indexed = duplicates.indexChatLine(chatLine, forView: viewIdentifier)
		defer {
			applyPendingRedaction(to: chatLine, inView: viewIdentifier)
			storePendingReactions(to: chatLine, inView: viewIdentifier)
		}
		session.write(entry) { [weak self] outcome in
			guard let self else { return }
			if case .accepted = outcome {
				// A preceding clear may have removed an earlier contribution
				// with this identity while the replacement write was queued.
				duplicates.indexChatLine(chatLine, forView: viewIdentifier)
				return
			}
			if indexed {
				duplicates.forgetLines([chatLine.uniqueIdentifier], inView: viewIdentifier)
			}
			recovery.storageFailure = switch outcome {
			case let .failed(reason): reason
			case .accepted, .unavailable: PromptStrings.Logging.scrollbackFailureBody
			}
		}
	}

	/// Updates a confirmed outgoing message without inserting a second history row.
	func replaceEntry(_ entry: ScrollbackEntry, for line: ChatLine) {
		duplicates.replaceChatLine(line, forView: entry.viewIdentifier)
		defer { storePendingReactions(to: line, inView: entry.viewIdentifier) }
		session.replace(entry) { [weak self] outcome in
			guard let self else { return }
			switch outcome {
			case .replaced, .missing: break
			case .unavailable: recovery.storageFailure = PromptStrings.Logging.scrollbackFailureBody
			case let .failed(reason): recovery.storageFailure = reason
			}
		}
	}

	/** Overwrites the stored line a redaction names, so the deleted text is
	 gone from history and not only from the screen.

	 A redaction can arrive before the line it names has been stored, as a
	 history replay or a line still rendering. The identifier is then kept and
	 applied the moment such a line is written, so the text is never stored
	 after it was deleted. */
	func redactMessage(withIdentifier messageIdentifier: String, inView viewIdentifier: String) {
		guard messageIdentifier.isEmpty == false else { return }
		pendingReactions[viewIdentifier]?.removeAll(for: MessageIdentifierKey(messageIdentifier))
		session.redact(messageIdentifier: messageIdentifier, inView: viewIdentifier) { [weak self] outcome in
			guard let self else { return }
			switch outcome {
			case let .redacted(line):
				duplicates.replaceChatLine(line, forView: viewIdentifier)
				pendingRedactions[viewIdentifier]?.remove(MessageIdentifierKey(messageIdentifier))
				if pendingRedactions[viewIdentifier]?.isEmpty == true {
					pendingRedactions.removeValue(forKey: viewIdentifier)
				}
			case .missing:
				rememberPendingRedaction(messageIdentifier, inView: viewIdentifier)
			case .unavailable:
				recovery.storageFailure = PromptStrings.Logging.scrollbackFailureBody
			case let .failed(reason):
				recovery.storageFailure = reason
			}
		}
	}

	/// Message identifiers redacted before their line was stored, per view.
	/// Bounded: an identifier is dropped when it is applied, the oldest are
	/// dropped first beyond the ceiling, and a forgotten view drops them all.
	private var pendingRedactions: [String: ScrollbackPendingRedactions] = [:]
	private static let pendingRedactionLimit = 512

	private func rememberPendingRedaction(_ messageIdentifier: String, inView viewIdentifier: String) {
		pendingRedactions[viewIdentifier, default: ScrollbackPendingRedactions(limit: Self.pendingRedactionLimit)]
			.insert(MessageIdentifierKey(messageIdentifier))
	}

	/// Whether a redaction of `messageIdentifier` waits for its line in the view.
	func hasPendingRedaction(_ messageIdentifier: String, inView viewIdentifier: String) -> Bool {
		pendingRedactions[viewIdentifier]?.contains(MessageIdentifierKey(messageIdentifier)) == true
	}

	/// Whether a line about to be stored was already redacted, in which case
	/// the redaction is queued behind its write.
	private func applyPendingRedaction(to chatLine: ChatLine, inView viewIdentifier: String) {
		guard let identifier = chatLine.messageIdentifier, identifier.isEmpty == false,
		      pendingRedactions[viewIdentifier]?.contains(MessageIdentifierKey(identifier)) == true
		else { return }
		redactMessage(withIdentifier: identifier, inView: viewIdentifier)
	}

	// MARK: - Reactions

	/// Changes to reactions no stored line has taken yet, per view.
	private var pendingReactions: [String: ScrollbackPendingReactions] = [:]
	private static let pendingReactionLimit = 1024

	/** Applies `update` to the reactions of the stored line `messageIdentifier`
	 names.

	 A message that is not stored yet takes it once it is: the change waits, in
	 memory only, and is applied again when the line is written. */
	func updateReactions(_ update: ReactionUpdate, toMessage messageIdentifier: String, inView viewIdentifier: String) {
		guard messageIdentifier.isEmpty == false else { return }
		let message = MessageIdentifierKey(messageIdentifier)
		let identifier = pendingReactions[
			viewIdentifier, default: ScrollbackPendingReactions(limit: Self.pendingReactionLimit)
		].add(update, to: message)
		store(update, as: identifier, toMessage: message, inView: viewIdentifier)
	}

	/// `line` with the changes that are still waiting for it, for a line that
	/// is about to be drawn or stored.
	func applyingPendingReactions(to line: ChatLine, inView viewIdentifier: String) -> ChatLine {
		var line = line
		for change in changesWaiting(for: line, inView: viewIdentifier) {
			_ = line.apply(change.update)
		}
		return line
	}

	private func changesWaiting(
		for line: ChatLine, inView viewIdentifier: String
	) -> [ScrollbackPendingReactions.Change] {
		guard let pending = pendingReactions[viewIdentifier], let identifier = line.messageIdentifier else { return [] }
		return pending.changes(for: MessageIdentifierKey(identifier))
	}

	/// Queues what waits for `line` behind the write of it.
	private func storePendingReactions(to line: ChatLine, inView viewIdentifier: String) {
		for change in changesWaiting(for: line, inView: viewIdentifier) {
			store(change.update, as: change.id, toMessage: MessageIdentifierKey(line.messageIdentifier ?? ""),
			      inView: viewIdentifier)
		}
	}

	private func store(
		_ update: ReactionUpdate, as identifier: Int, toMessage message: MessageIdentifierKey, inView viewIdentifier: String
	) {
		session.updateReactions(update, messageIdentifier: message.rawValue, inView: viewIdentifier) { [weak self] outcome in
			guard let self else { return }
			switch outcome {
			case .replaced: pendingReactions[viewIdentifier]?.remove(identifier, for: message)
			case .missing: break
			case .unavailable: recovery.storageFailure = PromptStrings.Logging.scrollbackFailureBody
			case let .failed(reason): recovery.storageFailure = reason
			}
		}
	}

	/// Drops a view's history. `forget` also drops what the store remembers
	/// about the view itself, which is what a conversation being removed asks for;
	/// clearing a conversation the reader is still in does not.
	/// The returned task finishes when the removal has run, for a caller that
	/// has to know; the removal itself takes its turn behind the view's queued
	/// writes either way.
	@discardableResult
	func removeHistory(forView viewIdentifier: String, forget: Bool) -> Task<Void, Never> {
		let removedGenerations = duplicates.beginRemoval(inView: viewIdentifier)
		let (finished, finish) = AsyncStream<Void>.makeStream()
		let queued = session.removeHistory(forView: viewIdentifier, forget: forget) { [weak self] outcome in
			defer { finish.finish() }
			guard let self else { return }
			switch outcome {
			case .deleted:
				duplicates.removeGenerations(removedGenerations, inView: viewIdentifier)
				if forget {
					duplicates.forgetViewIfEmpty(viewIdentifier)
					/* A conversation that is gone has no line left in flight. A
					 reset keeps them: the reader is still in the view, and a
					 line still rendering there must be redacted when it lands. */
					pendingRedactions.removeValue(forKey: viewIdentifier)
					pendingReactions.removeValue(forKey: viewIdentifier)
				}
				recovery.deletionFailures.removeValue(forKey: viewIdentifier)
			case let .failed(reason): recovery.deletionFailures[viewIdentifier] = reason
			case .unavailable: recovery.deletionFailures[viewIdentifier] = PromptStrings.Logging.scrollbackFailureBody
			}
		}
		if queued == false {
			finish.finish()
		}
		return Task {
			for await _ in finished {}
		}
	}

	func retryLoading() async -> Bool {
		await termination.waitForSave()
		await session.drain()
		guard await session.retryLoading() else { return false }
		switch await session.saveData() {
		case .saved:
			if termination.isPending {
				if case let .failed(reason) = await session.prepareForTermination() {
					recovery.storageFailure = reason
					return false
				}
				recovery.storageFailure = nil
				termination.complete()
			} else {
				recovery.storageFailure = nil
			}
			return true
		case let .failed(reason): recovery.storageFailure = reason; return false
		}
	}

	/// Moves a history file that cannot be read out of the way and starts a new
	/// one. Reports whether history works again.
	func startNewHistory() async -> Bool {
		switch await session.setAsideDatabase() {
		case .moved, .unavailable:
			return await retryLoading()
		case let .failed(reason):
			recovery.storageFailure = String(localized: .ChatHistory.historySetAsideFailed(reason))
			return false
		}
	}

	func fetchOutcome(_ request: ScrollbackFetchRequest) async -> ScrollbackFetchOutcome {
		await session.fetchOutcome(request)
	}

	/// Searches the stored text of the views the query names.
	func search(_ query: ScrollbackSearchQuery) async -> ScrollbackSearchOutcome {
		await session.search(query)
	}
}
