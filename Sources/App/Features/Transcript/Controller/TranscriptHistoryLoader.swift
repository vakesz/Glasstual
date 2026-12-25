// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What puts stored lines into a transcript: the initial replay, the older pages
 the reader pulls in and the lines a catch-up recovers. The server's pages and
 the window around a line a search found are its two parts, ``server`` and
 ``window``.

 The host draws and prints; its render queue is shared, so what is loaded here
 and what arrives meanwhile reach the view in one order. */
final class TranscriptHistoryLoader {
	/// One page of local scrollback. Shared so the initial replay and the
	/// older-page fetch cannot drift apart.
	private static let pageSize: UInt = 100

	private weak var host: (any TranscriptHistoryHost)?
	private let source: TranscriptHistorySource
	private let scrollback: Scrollback
	private let renderScheduler: TranscriptRenderScheduler

	/// The local load status and the failures the banner presents.
	let recovery = TranscriptHistoryRecovery()
	/// The server's half, which takes over where the store ends.
	private(set) lazy var server = TranscriptServerHistoryPager(
		host: host, loader: self, recovery: recovery, scrollback: scrollback
	)
	/// The way to a stored line the transcript does not hold, and back.
	private(set) lazy var window = TranscriptHistoryWindow(
		host: host, loader: self, source: source, scrollback: scrollback, renderScheduler: renderScheduler
	)

	private(set) var olderPageTask: Task<Void, Never>?
	private(set) var retryTask: Task<Void, Never>?
	/// The oldest line shown when the store had nothing before it.
	private(set) var storeExhaustedBefore: String?
	/// Where the initial read ends. Lines newer than this are printed, not read.
	private var initialReadLimit = Date(timeIntervalSince1970: 0)

	init(
		host: any TranscriptHistoryHost, source: TranscriptHistorySource,
		scrollback: Scrollback, renderScheduler: TranscriptRenderScheduler
	) {
		self.host = host
		self.source = source
		self.scrollback = scrollback
		self.renderScheduler = renderScheduler
	}

	isolated deinit {
		retryTask?.cancel()
		olderPageTask?.cancel()
	}

	private func acceptsRenderGeneration(_ generation: Int) -> Bool {
		host?.acceptsRenderGeneration(generation) == true
	}

	/// Drops the reads in flight. Lines already handed to the render queue are
	/// the queue's to drop.
	func cancel() {
		retryTask?.cancel()
		retryTask = nil
		recovery.isRetrying = false
		olderPageTask?.cancel()
		olderPageTask = nil
		recovery.endOlderPage()
		storeExhaustedBefore = nil
		server.cancel()
		recovery.olderFailure = nil
	}

	// MARK: - The initial replay

	/// Reads the newest stored page as it stands now.
	func loadUpToNow() {
		initialReadLimit = Date()
		reload()
	}

	func reloadIfNeeded() {
		guard host?.viewIsLoaded == true, !recovery.isLoaded, !recovery.isReloading else {
			return
		}
		reload()
	}

	func reload() {
		guard let host, !host.terminating, !recovery.isReloading else {
			return
		}
		let firstLoad = !recovery.hasEverLoaded
		let includeStoredHistory = loadPolicy(firstLoad: firstLoad).includesStoredHistory
		if source.loadsLazily(), !host.viewIsVisible {
			return
		}

		/* The latch closes only for a fetch that reached the pipeline. Nothing
		 else reopens it: a view that latched on a job it never submitted would
		 refuse every later reload and park its deferred prepends for good. */
		if fetchHistory(firstLoad: firstLoad, includeStoredHistory: includeStoredHistory) {
			recovery.beginReload()
		}
	}

	/// The rule for this view's stored scrollback, from its conversation and the
	/// reader's settings.
	func loadPolicy(firstLoad: Bool) -> HistoryLoadPolicy {
		let conversation = host?.associatedConversation
		return HistoryLoadPolicy(
			firstLoad: firstLoad,
			reloadsScrollbackOnLaunch: source.reloadsScrollbackOnLaunch(),
			isConsole: conversation?.isConsole == true,
			isDirectChat: conversation?.isDirectChat == true,
			isDirect: conversation?.isDirect == true,
			remembersDirectConversations: SettingsKeys.Appearance.rememberDirectConversations.value
		)
	}

	/// Submits the initial history read, and reports whether it was submitted.
	/// A view with nothing to attribute the lines to, or no pipeline left to
	/// render them, enqueues nothing and starts no replay.
	private func fetchHistory(firstLoad: Bool, includeStoredHistory: Bool) -> Bool {
		guard let host, let item = host.associatedItem, host.acceptsRenderJobs else {
			return false
		}
		let viewIdentifier = item.uniqueIdentifier
		let replayedResults = host.beginHistoryReplay()
		let context = host.makeHistoryRenderContext()
		let generation = renderScheduler.generation
		let fetch = source.fetchPage
		let request = ScrollbackFetchRequest(
			viewIdentifier: viewIdentifier,
			kind: .rowPage(before: nil, fetchLimit: Self.pageSize, limitToDate: initialReadLimit)
		)
		/* Everything the render needs is a value, so the fetch is awaited inside
		 the job rather than before it. The job is standalone, so later prints do
		 not queue behind the fetch; the projection's replay buffer is what holds
		 them until the history has been applied. */
		return host.enqueueRenderJob(isStandalone: true, cost: .io) { [weak self] in
			let outcome = includeStoredHistory ? await fetch(request) : .page([])
			guard let self, !Task.isCancelled, await acceptsRenderGeneration(generation) else { return nil }
			return TranscriptHistoryMerge.render(outcome, replaying: replayedResults, context: context)
		} apply: { [weak self] (loaded: TranscriptHistoryRenderOutput) in
			self?.applyReloadedHistory(loaded, forView: viewIdentifier, firstLoad: firstLoad)
		}
	}

	private func applyReloadedHistory(
		_ loaded: TranscriptHistoryRenderOutput, forView viewIdentifier: String, firstLoad: Bool
	) {
		guard let host else { return }
		recovery.initialFailure = loaded.failure
		scrollback.duplicates.indexChatLines(loaded.scrollbackLines, forView: viewIdentifier)
		let results = host.noteStoredHistory(loaded.scrollbackLines, results: loaded.results, firstLoad: firstLoad)
		enqueueReloadedLines(Array(results.suffix(host.bufferPolicy.hardLimit)), isReload: !firstLoad) { [weak self] in
			self?.continueReplay(fetchSucceeded: loaded.fetchSucceeded)
		}
	}

	private func enqueueReloadedLines(
		_ results: [TranscriptRenderResult],
		isReload: Bool,
		completion: @escaping @MainActor () -> Void
	) {
		let generation = renderScheduler.generation
		var applications: [@MainActor () -> Void] = []
		for start in stride(from: 0, to: results.count, by: 32) {
			let chunk = Array(results[start ..< min(start + 32, results.count)])
			applications.append { [weak self] in
				guard let self, acceptsRenderGeneration(generation) else { return }
				host?.applyReloadedLines(chunk, isReload: isReload || start > 0)
			}
		}
		applications.append { [weak self] in
			guard let self, acceptsRenderGeneration(generation) else { return }
			completion()
		}
		renderScheduler.prioritize(applications)
	}

	/// Draws the lines printed while the history was read, until none are left
	/// and the replay is over.
	private func continueReplay(fetchSucceeded: Bool) {
		guard let host else { return }
		let pending = host.continueHistoryReplay()
		guard pending.isEmpty else {
			enqueueReloadedLines(pending, isReload: true) { [weak self] in
				self?.continueReplay(fetchSucceeded: fetchSucceeded)
			}
			return
		}
		recovery.finishReload(succeeded: fetchSucceeded)
		host.noteHistoryWasShown()
		renderScheduler.releaseHeldApplications()
	}

	/// Waits, a bounded number of turns, for a history read in flight.
	func settleInitialLoad() async {
		guard let host else { return }
		var turns = 0
		while recovery.isReloading, turns < 50, !host.terminating {
			await host.drainRenderJobs()
			await Task.yield()
			turns += 1
		}
	}

	// MARK: - Older pages

	func loadOlder() {
		guard let host, !host.terminating, !recovery.isReloading, !recovery.isLoadingOlderPage,
		      server.handshake.request == nil,
		      let item = host.associatedItem,
		      let backingView = host.backingView, backingView.displayedBounds.remainingCapacity > 0,
		      let oldestDisplayedLineNumber = host.oldestLineNumber
		else { return }
		if storeExhaustedBefore == oldestDisplayedLineNumber {
			server.requestPage()
			return
		}
		recovery.beginOlderPage()
		recovery.olderFailure = nil
		let generation = renderScheduler.generation
		let fetch = source.fetchPage
		let kind: ScrollbackFetchRequest.Kind
		let limit = UInt(min(Int(Self.pageSize), backingView.displayedBounds.remainingCapacity))
		if let cursor = backingView.oldestDisplayedLine?.historyCursor {
			kind = .rowPage(before: cursor, fetchLimit: limit, limitToDate: nil)
		} else {
			kind = .before(uniqueIdentifier: oldestDisplayedLineNumber, fetchLimit: limit, limitToDate: nil)
		}
		let request = ScrollbackFetchRequest(viewIdentifier: item.uniqueIdentifier, kind: kind)
		olderPageTask = Task { @MainActor [weak self] in
			let outcome = await fetch(request)
			guard let self, !Task.isCancelled, acceptsRenderGeneration(generation) else { return }
			applyOlderPage(outcome, of: request, before: oldestDisplayedLineNumber)
		}
	}

	private func applyOlderPage(
		_ outcome: ScrollbackFetchOutcome, of request: ScrollbackFetchRequest, before oldestDisplayedLineNumber: String
	) {
		guard host?.oldestLineNumber == oldestDisplayedLineNumber else {
			recovery.endOlderPage()
			return
		}
		let storedEntries: [ScrollbackEntry]
		switch outcome {
		case let .page(entries): storedEntries = entries
		case let .failed(failure):
			recovery.endOlderPage()
			recovery.olderFailure = failure
			return
		case .cancelled:
			recovery.endOlderPage()
			return
		}
		let ordered: [ScrollbackEntry] = if case .rowPage = request.kind {
			Array(storedEntries.reversed())
		} else {
			storedEntries
		}
		let decoded = ScrollbackSession.decode(ordered)
		guard decoded.isWholePage else {
			recovery.endOlderPage()
			recovery.olderFailure = .invalidEntry
			return
		}
		guard decoded.lines.isEmpty == false else {
			recovery.endOlderPage()
			storeExhaustedBefore = oldestDisplayedLineNumber
			server.requestPage()
			return
		}
		prepend(decoded.lines, before: oldestDisplayedLineNumber, cursors: ordered.map(\.cursor))
	}

	/// The store has nothing before what is shown now.
	func noteStoreExhausted() {
		storeExhaustedBefore = host?.oldestLineNumber
	}

	/** Renders older lines and puts them above what the view shows.

	 `archivesForStorage` is for lines the store does not have yet, a server
	 page: they are archived beside the render, off the main actor, and handed
	 to `completion` with the identifiers the view accepted. */
	func prepend(
		_ chatLines: [ChatLine], before expectedOldest: String? = nil, cursors: [ScrollbackRowCursor?] = [],
		archivesForStorage: Bool = false,
		completion: (@MainActor (_ accepted: [String], _ entries: [ScrollbackEntry]) -> Void)? = nil
	) {
		guard let host, !host.terminating, !chatLines.isEmpty, let item = host.associatedItem else {
			completion?([], [])
			return
		}
		let viewIdentifier = item.uniqueIdentifier
		let context = host.makeHistoryRenderContext()
		let lines = chatLines.enumerated().map {
			ChatLineSnapshot(
				$0.element,
				in: context,
				historyCursor: cursors.indices.contains($0.offset) ? cursors[$0.offset] : nil
			)
		}
		host.enqueueRenderJob(isStandalone: false, cost: .cpu) {
			(
				results: TranscriptController.renderJob(lines, context: context),
				entries: archivesForStorage ? chatLines.map { $0.scrollbackEntry(forView: viewIdentifier) } : []
			)
		} apply: { [weak self] (rendered: (results: [TranscriptRenderResult], entries: [ScrollbackEntry])) in
			self?.applyAfterReplay { loader in
				let accepted = loader.applyPrependedLines(
					chatLines,
					results: rendered.results,
					before: expectedOldest,
					forView: viewIdentifier
				)
				completion?(accepted, rendered.entries)
			}
		}
	}

	private func applyPrependedLines(
		_ chatLines: [ChatLine], results: [TranscriptRenderResult], before expectedOldest: String?,
		forView viewIdentifier: String
	) -> [String] {
		if expectedOldest != nil {
			recovery.endOlderPage()
		}
		guard let host, expectedOldest == nil || host.oldestLineNumber == expectedOldest else { return [] }
		let rows = results.map { host.applyingCurrentState(to: $0.transcriptLine) }
		let accepted = Set(host.backingView?.prependLines(rows) ?? [])
		host.forgetReactions(for: rows.filter { !accepted.contains($0.lineNumber) }.compactMap(\.messageIdentifier))
		scrollback.duplicates.indexChatLines(
			zip(chatLines, results).filter { accepted.contains($0.1.lineNumber) }.map(\.0), forView: viewIdentifier
		)
		return results.map(\.lineNumber).filter { accepted.contains($0) }
	}

	/// Runs `apply` now, or once the replay under way has drawn its lines.
	private func applyAfterReplay(_ apply: @escaping @MainActor (TranscriptHistoryLoader) -> Void) {
		let generation = renderScheduler.generation
		let application: @MainActor () -> Void = { [weak self] in
			guard let self, acceptsRenderGeneration(generation) else { return }
			apply(self)
		}
		if recovery.isReloading {
			renderScheduler.hold(application)
		} else {
			application()
		}
	}

	// MARK: - Recovered lines

	/** Stores lines that fall somewhere before the live end, and draws them
	 between the lines they fall between.

	 Only a transcript that has read its history, or is reading it, draws them:
	 one that has not reads them from the store with everything else when it
	 does, and a window of stored history keeps what it shows. Lines that
	 arrive during a read wait for it to end, so they are placed among every
	 line that read brings back. */
	func archiveRecovered(_ chatLines: [ChatLine]) {
		guard let host, !host.terminating, let item = host.associatedItem, chatLines.isEmpty == false else { return }
		let viewIdentifier = item.uniqueIdentifier
		for line in chatLines {
			scrollback.writeNewEntry(line.scrollbackEntry(forView: viewIdentifier), for: line)
		}
		guard host.backingView != nil, recovery.isDetachedFromLive == false,
		      recovery.isLoaded || recovery.isReloading
		else { return }
		let context = host.makeHistoryRenderContext()
		let snapshots = chatLines.map { ChatLineSnapshot($0, in: context) }
		host.enqueueRenderJob(isStandalone: false, cost: .cpu) {
			TranscriptController.renderJob(snapshots, context: context)
		} apply: { [weak self] (results: [TranscriptRenderResult]) in
			self?.applyAfterReplay { $0.applyRecoveredLines(results) }
		}
	}

	private func applyRecoveredLines(_ results: [TranscriptRenderResult]) {
		guard recovery.isDetachedFromLive == false, let host, let backingView = host.backingView else { return }
		let rows = results.map { host.applyingCurrentState(to: $0.transcriptLine) }
		let placed = backingView.insertRecoveredLines(rows)
		host.forgetReactions(for: rows.filter { !placed.accepted.contains($0.lineNumber) }.compactMap(\.messageIdentifier))
		/* Lines older than everything drawn are in the store now, so a store
		 that had nothing older has something again. */
		if placed.heldBack.isEmpty == false {
			storeExhaustedBefore = nil
		}
		/* A boundary kept by time belongs on the first line after it, which
		 may now be one of these. */
		if placed.accepted.isEmpty == false {
			host.redrawTimedUnreadMarker()
		}
	}

	// MARK: - Retrying

	func retry() {
		guard let host, !recovery.isRetrying else { return }
		if host.terminating {
			retryStorageOnly()
			return
		}
		guard !recovery.isReloading else { return }
		let generation = renderScheduler.generation
		let storage = scrollback
		/* The banner outlives the controller, so the recovery state is held
		 strongly and cleared on every exit: a retry whose controller died
		 mid-flight otherwise left the spinner turning for good. */
		let recovery = recovery
		recovery.isRetrying = true
		retryTask = Task { @MainActor [weak self] in
			defer { recovery.isRetrying = false }
			let available = await storage.retryLoading()
			guard let self, let host = self.host, !Task.isCancelled, acceptsRenderGeneration(generation) else { return }
			if available {
				if !recovery.isLoaded {
					reload()
				} else if recovery.olderFailure != nil {
					storeExhaustedBefore = nil
					loadOlder()
				}
				await host.drainRenderJobs()
			} else if recovery.initialFailure == nil {
				recovery.initialFailure = .unavailable
			}
		}
	}

	/** The repair a retired view can still make.

	 Its transcript is gone, so reopening the store is the whole of it — and it
	 is the repair whichever message the banner is showing asks for, whether the
	 failure was recorded against this view or against the store itself.
	 Succeeding retires this view's own failures with it: nothing is going to
	 read history into a transcript that no longer exists. */
	private func retryStorageOnly() {
		guard recovery.localMessage != nil || scrollback.recovery.localMessage != nil else { return }
		recovery.isRetrying = true
		/* The banner outlives the controller, so the state is held strongly:
		 whoever is still watching it has to see the spinner stop. */
		let state = recovery
		let storage = scrollback
		retryTask = Task { @MainActor [weak self] in
			let available = await storage.retryLoading()
			if available, let self {
				recovery.initialFailure = nil
				recovery.olderFailure = nil
			}
			state.isRetrying = false
		}
	}
}
