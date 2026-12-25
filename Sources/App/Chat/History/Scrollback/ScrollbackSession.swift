// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

private nonisolated let scrollbackSessionLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "ScrollbackSession"
)

/** Coordinates the in-process history store and runs what is asked of it in the
 order it was asked.

 The one ordering point in the scrollback: a line has to be stored before a
 later clear of the same view drops it, and a page has to see the lines queued
 ahead of it, so every change goes through ``changes`` and every fetch waits for
 what was asked before it. Below this, ``ScrollbackStore`` owns the Core Data
 transaction and nothing else. */
actor ScrollbackSession {
	/// One change to stored history, run in its turn.
	private typealias Change = @Sendable () async -> Void

	/** Where the database stands for this process.

	 Shutting down is an axis of its own rather than a case here: the close a
	 termination performs can fail, and the caller is then free to retry it, so
	 whatever the database was before has to survive the attempt. */
	private nonisolated enum LoadState {
		case unloaded
		case loading(Task<Bool, Never>)
		case loaded
		case unavailable
	}

	/** The changes asked for, in that order.

	 A `nonisolated let` continuation because `yield` is synchronous: the order the
	 caller asks in is the order the pump runs them in, which entering this actor
	 would not preserve — the order suspended callers resume in is unspecified. One
	 queue rather than one per view, because the store runs one transaction at a
	 time and a second queue would only move the wait. */
	private nonisolated let changes: AsyncStream<Change>.Continuation
	private let location: @Sendable () async -> ScrollbackLocation?
	private let store: ScrollbackStore
	/** Where a database that will not open is reported.

	 Storage presents nothing itself: the in-transcript recovery banner already
	 draws every other storage failure and is the only place the retry is
	 offered, so an open failure is recorded there too. */
	private let reportFailure: @MainActor @Sendable (String) -> Void
	/// Told after each open whether the file turned out to be unreadable.
	private let noteUnreadable: @MainActor @Sendable (Bool) -> Void
	/// The upgrade's progress as the store reports it, when this session owns a
	/// stream for it. Finished with the session.
	private nonisolated let migrationProgress: AsyncStream<Double>.Continuation?
	private var loadState = LoadState.unloaded
	private var isTerminating = false

	var isLoaded: Bool {
		if case .loaded = loadState {
			true
		} else {
			false
		}
	}

	var isUnavailable: Bool {
		if case .unavailable = loadState {
			true
		} else {
			false
		}
	}

	/// The session over the database at `location`, for the history that owns
	/// `duplicates` and `recovery`.
	init(
		location: ScrollbackLocation?,
		duplicates: ScrollbackDuplicateIndex,
		recovery: ScrollbackStorageRecovery,
		filenameSetting: ScrollbackFilenameSetting = .stored
	) {
		/* One stream, drained by one task: a task per report would reach the main
		 actor in no particular order, and a late fraction would then replace
		 the final one. */
		let (progress, reportProgress) = AsyncStream<Double>.makeStream()
		Task { @MainActor in
			await recovery.consume(progress)
		}
		self.init(
			store: ScrollbackStore(
				filenameSetting: filenameSetting,
				migrationProgress: { fraction in
					reportProgress.yield(fraction)
				},
				/* A save the store made on its own did not land: the banner shows
					the reason, as it does for a failed write. */
				saveFailureHandler: { @MainActor reason in
					recovery.storageFailure = reason
				},
				/* The store is about to drop these lines, so the duplicate index
					withdraws what they contributed. The transcript retires its own
					cursors when the rows leave the document. */
				deletionHandler: { @MainActor identifiers, viewIdentifier in
					duplicates.forgetLines(identifiers, inView: viewIdentifier)
				}
			),
			location: { location },
			reportFailure: { recovery.storageFailure = $0 },
			noteUnreadable: { recovery.canStartNewHistory = $0 },
			migrationProgress: reportProgress
		)
	}

	/// A session over a database that is where it belongs, and never moved.
	init(
		store: ScrollbackStore,
		databaseDirectory: @escaping @Sendable () async -> String?,
		reportFailure: @escaping @MainActor @Sendable (String) -> Void,
		noteUnreadable: @escaping @MainActor @Sendable (Bool) -> Void = { _ in }
	) {
		self.init(
			store: store,
			location: { await databaseDirectory().map { ScrollbackLocation(directory: $0) } },
			reportFailure: reportFailure,
			noteUnreadable: noteUnreadable,
			migrationProgress: nil
		)
	}

	private init(
		store: ScrollbackStore,
		location: @escaping @Sendable () async -> ScrollbackLocation?,
		reportFailure: @escaping @MainActor @Sendable (String) -> Void,
		noteUnreadable: @escaping @MainActor @Sendable (Bool) -> Void,
		migrationProgress: AsyncStream<Double>.Continuation?
	) {
		self.store = store
		self.migrationProgress = migrationProgress
		self.location = location
		self.reportFailure = reportFailure
		self.noteUnreadable = noteUnreadable
		let (queued, continuation) = AsyncStream<Change>.makeStream()
		changes = continuation
		/* The pump holds the queue and not the session, so a session nobody else
		 holds still deinitializes; what is queued holds it until it has run. */
		Task {
			for await change in queued {
				await change()
			}
		}
	}

	deinit {
		changes.finish()
		migrationProgress?.finish()
	}

	// MARK: - Decoding

	/** The lines a stored page holds, and whether every row in it decoded.

	 Both readers of a page answer a shortfall the same way — the page they were
	 handed is not the page they asked for, so it is reported as
	 ``ScrollbackFetchFailure/invalidEntry`` — and the rows that did decode are
	 still worth drawing. Stating both here is what keeps the rule from being
	 counted out again at each call site. */
	nonisolated static func decode( // nonisolated: pure
		_ storedEntries: [ScrollbackEntry]
	) -> (lines: [ChatLine], isWholePage: Bool) {
		let lines: [ChatLine] = storedEntries.compactMap { scrollbackEntry in
			guard let chatLine = ChatLine(entry: scrollbackEntry) else {
				scrollbackSessionLogger.error(
					"Failed to decode a stored line \(scrollbackEntry.uniqueIdentifier, privacy: .public)"
				)
				return nil
			}
			return chatLine
		}
		return (lines, lines.count == storedEntries.count)
	}

	// MARK: - Lifecycle

	@discardableResult
	private func ensureLoaded() async -> Bool {
		guard isTerminating == false else {
			return false
		}
		switch loadState {
		case .loaded:
			return true
		case .unavailable:
			return false
		case let .loading(task):
			return await task.value && isTerminating == false
		case .unloaded:
			let task = Task { await self.loadDatabase() }
			loadState = .loading(task)
			return await task.value && isTerminating == false
		}
	}

	private func loadDatabase() async -> Bool {
		guard let location = await location() else {
			// Setup has not supplied a directory yet; no database open has failed.
			loadState = .unloaded
			return false
		}
		guard isTerminating == false else { return false }
		let outcome = await store.openDatabase(at: location)
		/* Termination can begin while the store is opening. Keep the state that
		 reflects the store's completed open, even though this caller must report
		 unavailable: a failed close rolls `isTerminating` back, and that session
		 has to be usable rather than remain attached to its completed load task. */
		guard isTerminating == false else {
			loadState = outcome.isOpen ? .loaded : .unavailable
			return false
		}

		switch outcome {
		case .opened:
			loadState = .loaded
			scrollbackSessionLogger.debug("Successfully opened the scrollback database")
			await noteUnreadable(false)
			await applyMaximumLineCount()
		case let .failed(reason, isUnreadable):
			// Latch before the hop to the main actor, which suspends this actor.
			loadState = .unavailable
			scrollbackSessionLogger
				.error("Failed to open the scrollback database: \(reason ?? "no reason given", privacy: .public)")
			await noteUnreadable(isUnreadable)
			/* The banner is the only place the failure reaches the reader, so it
			 carries what the store knows rather than an empty body. */
			await reportFailure(
				reason.map(PromptStrings.Logging.lastError) ?? PromptStrings.Logging.scrollbackFailureBody
			)
		}

		return outcome.isOpen
	}

	/// Retries the selected database after recovery, without replacing its file.
	/// Ordinary writes and fetches never clear an actual open failure.
	@discardableResult
	func retryLoading() async -> Bool {
		guard isTerminating == false else { return false }
		if isUnavailable {
			loadState = .unloaded
		}
		return await ensureLoaded()
	}

	/// Sets an unreadable database aside. The next load starts a new one.
	func setAsideDatabase() async -> ScrollbackSetAsideOutcome {
		guard isTerminating == false, isUnavailable, let location = await location() else { return .unavailable }
		return await store.setAsideDatabase(inDirectory: location.directory)
	}

	func applyMaximumLineCount() async {
		await store.setMaximumLineCount(SettingsKeys.Logging.scrollbackSaveLimit.detachedValue)
	}

	// MARK: - The order changes are asked in

	/// Queues the stored-line ceiling behind the changes already asked for, so a
	/// new limit is applied after the writes that preceded it and never before.
	nonisolated func enqueueMaximumLineCountUpdate() { // nonisolated: pure
		queue { [self] in
			await applyMaximumLineCount()
		}
	}

	/** Queues an archived line for storage, behind the changes already asked for.

	 Nonisolated so that asking costs the caller nothing: the caller is the main
	 actor printing a line, and the order it prints in is the order the lines are
	 stored in. `completion` reports what the store answered, on the main actor. */
	nonisolated func write( // nonisolated: pure
		_ entry: ScrollbackEntry,
		completion: @escaping @MainActor @Sendable (ScrollbackWriteOutcome) -> Void
	) {
		changes.yield { [self] in
			let outcome = await writeEntry(entry)
			await completion(outcome)
		}
	}

	/// Replacement follows its original write and any clear already requested.
	nonisolated func replace( // nonisolated: pure
		_ entry: ScrollbackEntry,
		completion: @escaping @MainActor @Sendable (ScrollbackReplacementOutcome) -> Void
	) {
		changes.yield { [self] in
			let outcome = await replaceEntry(entry)
			await completion(outcome)
		}
	}

	private func replaceEntry(_ entry: ScrollbackEntry) async -> ScrollbackReplacementOutcome {
		guard await ensureLoaded(), !isTerminating else { return .unavailable }
		return await store.replaceChatLine(entry)
	}

	/// Redaction follows the write of the line it redacts and any clear already
	/// requested, for the same reason a replacement does.
	nonisolated func redact( // nonisolated: pure
		messageIdentifier: String,
		inView viewIdentifier: String,
		completion: @escaping @MainActor @Sendable (ScrollbackRedactionOutcome) -> Void
	) {
		changes.yield { [self] in
			let outcome = await redactEntry(messageIdentifier, inView: viewIdentifier)
			await completion(outcome)
		}
	}

	private func redactEntry(_ messageIdentifier: String, inView viewIdentifier: String) async -> ScrollbackRedactionOutcome {
		guard await ensureLoaded(), !isTerminating else { return .unavailable }
		return await store.redactChatLine(messageIdentifier: messageIdentifier, inView: viewIdentifier)
	}

	/// A reaction follows the write of the line it answers and any clear or
	/// redaction already requested.
	nonisolated func updateReactions( // nonisolated: pure
		_ update: ReactionUpdate,
		messageIdentifier: String,
		inView viewIdentifier: String,
		completion: @escaping @MainActor @Sendable (ScrollbackReplacementOutcome) -> Void
	) {
		changes.yield { [self] in
			let outcome = await updateStoredReactions(update, messageIdentifier: messageIdentifier, inView: viewIdentifier)
			await completion(outcome)
		}
	}

	private func updateStoredReactions(
		_ update: ReactionUpdate, messageIdentifier: String, inView viewIdentifier: String
	) async -> ScrollbackReplacementOutcome {
		guard await ensureLoaded(), !isTerminating else { return .unavailable }
		return await store.updateReactions(update, messageIdentifier: messageIdentifier, inView: viewIdentifier)
	}

	/// Queues a view's removal behind the writes already asked for it, and reports
	/// whether the queue took it.
	nonisolated func removeHistory( // nonisolated: pure
		forView viewIdentifier: String,
		forget: Bool,
		completion: @escaping @MainActor @Sendable (ScrollbackDeletionOutcome) -> Void
	) -> Bool {
		queue { [self] in
			let outcome = await removeHistory(viewIdentifier, forget: forget)
			await completion(outcome)
		}
	}

	/// Returns once every change asked for before now has run.
	nonisolated func drain() async { // nonisolated: pure
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			if queue({ continuation.resume() }) == false {
				continuation.resume()
			}
		}
	}

	@discardableResult
	private nonisolated func queue(_ change: @escaping Change) -> Bool { // nonisolated: pure
		if case .terminated = changes.yield(change) {
			return false
		}
		return true
	}

	// MARK: - Fetching

	func fetchOutcome(_ request: ScrollbackFetchRequest) async -> ScrollbackFetchOutcome {
		guard !isTerminating, !Task.isCancelled else { return .cancelled }
		guard await ensureLoaded()
		else { return isTerminating || Task.isCancelled ? .cancelled : .failed(.unavailable) }
		/* The page has to hold the lines asked for before it, so the fetch takes
		 its turn behind them rather than racing the store for admission. */
		await drain()
		guard !isTerminating, !Task.isCancelled else { return .cancelled }
		let outcome = await store.fetchOutcome(request)
		return isTerminating || Task.isCancelled ? .cancelled : outcome
	}

	/// Searches stored history after every change already asked for has run, so
	/// a line printed a moment ago is found.
	func search(_ query: ScrollbackSearchQuery) async -> ScrollbackSearchOutcome {
		guard !isTerminating, !Task.isCancelled else { return .cancelled }
		guard await ensureLoaded()
		else { return isTerminating || Task.isCancelled ? .cancelled : .unavailable }
		await drain()
		guard !isTerminating, !Task.isCancelled else { return .cancelled }
		let outcome = await store.search(query)
		return isTerminating || Task.isCancelled ? .cancelled : outcome
	}

	// MARK: - Writing

	/// Stores the line now, rather than in the order it was asked for; the caller
	/// that has to see the outcome in its own turn awaits this, and the printing
	/// path queues instead.
	@discardableResult
	func writeEntry(_ entry: ScrollbackEntry) async -> ScrollbackWriteOutcome {
		guard await ensureLoaded(), !isTerminating else { return .unavailable }
		return await store.writeChatLine(entry)
	}

	@discardableResult
	func removeHistory(_ viewIdentifier: String, forget: Bool) async -> ScrollbackDeletionOutcome {
		guard await ensureLoaded(), !isTerminating else { return .unavailable }
		return forget
			? await store.forgetView(viewIdentifier)
			: await store.resetData(forView: viewIdentifier)
	}

	func saveData() async -> ScrollbackSaveOutcome {
		await store.saveData()
	}

	// MARK: - Termination

	#if DEBUG
		/// Whether a termination attempt is in flight, for a test that has to
		/// synchronize with the moment it began rather than race it.
		var isTerminatingForTesting: Bool {
			isTerminating
		}
	#endif

	@discardableResult
	func prepareForTermination() async -> ScrollbackSaveOutcome {
		isTerminating = true
		if case let .loading(task) = loadState {
			_ = await task.value
		}
		let result = await store.close()
		/* A close that failed leaves the database where it was, so the caller
		 can retry it. */
		if case .saved = result {
			loadState = .unloaded
		} else {
			isTerminating = false
		}
		return result
	}
}
