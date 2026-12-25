// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import IRCProtocol
import os

private nonisolated let transcriptControllerLogger = Logger(
	subsystem: LogSubsystem.current,
	category: "TranscriptController"
)

@MainActor
final class TranscriptController: ChatItemPresenting {
	private(set) var backingView: TranscriptView?
	/// Where the commands the reader raises in this transcript are carried out.
	let commandSink: TranscriptCommandSink
	private(set) var viewIsLoaded = false
	private(set) weak var attachedWindow: MainWindow?
	var oldestLineNumber: String? {
		backingView?.displayedBounds.oldest
	}

	var newestLineNumber: String? {
		backingView?.displayedBounds.newest
	}

	private(set) var terminating = false
	/// Everything that puts stored lines into this transcript. This file owns
	/// live printing's queue and the view's life cycle.
	private(set) lazy var history = TranscriptHistoryLoader(
		host: self, source: historySource, scrollback: scrollback, renderScheduler: renderScheduler
	)
	private let historySource: TranscriptHistorySource
	/// The process-wide storage failures, which the banner composes with this
	/// view's own. Owned by the scrollback facade, not by any one transcript.
	var storageRecovery: ScrollbackStorageRecovery {
		scrollback.recovery
	}

	private let memberRenderCache = TranscriptMemberDirectoryCache()
	/// How senders' profiles draw, kept until the members, the profiles or the
	/// settings it was read from change.
	var senderPresentation: (key: SenderPresentationKey, value: ServerProfilePresentation)?
	/// Profile and picture changes that redraw this transcript's senders.
	let profileSubscriptions = NotificationSubscriptions()
	let inlineImageLoader: InlineImageLoader
	let highlightExpressions: TranscriptHighlightExpressions
	/// What a line is rendered against; one copy shared by every transcript.
	let settings: TranscriptSettingsStore
	let scrollback: Scrollback
	/// The profile pictures drawn in sender headers.
	let avatars: RemoteImageStore
	/// Where the questions this transcript's commands raise are asked.
	let prompts: any PromptPresenting
	private let theme: ThemeStore
	private weak var applicationState: (any ApplicationStatePresenting)?
	private(set) var scrollbackMutationTask: Task<Void, Never>?

	var highlightCursor = TranscriptHighlightCursor()
	/// Whether any line on screen is a highlight. Cheap: the transcript counts
	/// them as it is edited, and menu validation asks for this on every pass.
	var hasHighlightedLines: Bool {
		backingView?.hasHighlightedLines == true
	}

	/** The reactions to the messages on screen, by the message they answer: the
	 ones that arrived this session, and the ones a stored line carried.

	 Only for messages this controller still holds, in the view or in its
	 projection, or is about to: a reaction for anything else has no row to be
	 drawn on. Retired with the last row of their message. */
	var reactions = TranscriptReactionLedger()
	/// The messages deleted this session, checked against every row as it is
	/// drawn. See ``TranscriptRedactionLedger``.
	var redactions = TranscriptRedactionLedger()
	var lastLineStorage: ChatLine?
	/** The lines handed to `print` that have not been applied to the view yet.

	 Rendering continues off the main actor, so a line printed in this turn is
	 not shown yet. The read marker a server sends arrives in the same
	 turn as the burst it refers to, and answering it from the view alone would
	 miss every line of that burst.

	 The invariant is that what the pipeline drops, the seams forget: a line
	 leaves this list when it is applied, when the queued jobs are cancelled, and
	 when the view is torn down, so nothing here is ever a line the view will
	 never show. Single-purpose: the two conversation seams of
	 ``ChatItemPresenting`` — `newestConversationLineDate()` and
	 `conversationLineCount(after:)` — and `holdsMessage(withIdentifier:)` are the
	 only readers. */
	var awaitingRender = PendingLineQueue()
	var transcriptProjection = TranscriptProjectionState()
	var transcriptSessionBoundary = TranscriptSessionBoundaryState()

	/// This view's render pipeline and the applications it hands back.
	let renderScheduler = TranscriptRenderScheduler()

	/** The item this view draws, fixed when the controller is made.

	 Both references are weak, and both are optional to read. The chat session owns
	 the server sessions and each session owns its conversations; the window's
	 registry owns the controllers and drops them by identifier, so a controller
	 can still be reached for as long as the removal is in flight -- which is why
	 every read here is a `guard let`. */
	private(set) weak var associatedSession: ServerSession?
	private(set) weak var associatedConversation: Conversation?
	/// The item's identifier, which never changes once the controller is attached.
	private(set) var uniqueIdentifier = ""

	var associatedItem: ChatItem? {
		associatedConversation ?? associatedSession
	}

	var inlineMediaEnabledForView: Bool {
		guard let conversation = associatedConversation else {
			return false
		}
		return conversation.config.showsInlineMedia(settingsDefault: settings.current.showsInlineMedia)
	}

	var viewIsVisible: Bool {
		guard let attachedWindow else {
			return false
		}
		if let associatedConversation {
			return attachedWindow.isItemVisible(associatedConversation)
		}
		guard let associatedSession else {
			return false
		}
		return attachedWindow.isItemVisible(associatedSession)
	}

	/// Draws `item`: a server session's console, or one conversation in it. Its
	/// history is read from the scrollback unless `historySource` says otherwise.
	init(
		item: ChatItem, in window: MainWindow,
		dependencies: TranscriptDependencies, commands: TranscriptCommandSink,
		historySource: TranscriptHistorySource? = nil
	) {
		scrollback = dependencies.scrollback
		self.historySource = historySource ?? TranscriptHistorySource(scrollback: dependencies.scrollback)
		inlineImageLoader = dependencies.inlineImageLoader
		highlightExpressions = dependencies.highlightExpressions
		settings = dependencies.settings
		theme = dependencies.theme
		avatars = dependencies.avatars
		prompts = dependencies.prompts
		applicationState = dependencies.applicationState
		commandSink = commands
		associatedSession = item.associatedSession
		associatedConversation = item.associatedConversation
		uniqueIdentifier = item.uniqueIdentifier
		attachedWindow = window
		observeSenderProfiles()
		transcriptProjection.setCapacity(bufferPolicy.hardLimit)
		renderScheduler.start { [weak self] edits in
			if let backingView = self?.backingView {
				backingView.performEditingBatch(edits)
			} else {
				edits()
			}
		}
	}

	isolated deinit {
		associatedSession?.renderAdmission.retire(view: uniqueIdentifier)
		backingView?.clearLines()
		inlineImageLoader.cancelLoads(forView: uniqueIdentifier)
	}

	var bufferPolicy: TranscriptBufferLimits {
		TranscriptBufferLimits(setting: SettingsKeys.Logging.scrollbackVisibleLimit.value)
	}

	/// Makes the native AppKit transcript on first visibility. The controller
	/// itself stays live from registration so background transcript work does
	/// not depend on a view hierarchy.
	@discardableResult
	func ensureBackingView() -> TranscriptView {
		if let backingView {
			return backingView
		}
		let view = TranscriptView(viewController: self, themeStore: theme)
		view.senderProfile = { [weak self] nickname in self?.senderProfile(for: nickname) }
		backingView = view
		finishLoading(view)
		return view
	}

	/** Drops everything this view has queued and starts a fresh pipeline.

	 Invalidating first is what makes the cancellation take effect immediately:
	 a job that is already rendering finds its generation stale and applies
	 nothing, including one the history cancellation below answers. */
	private func cancelRenderJobs() {
		guard terminating == false else {
			return
		}
		renderScheduler.invalidate()
		history.cancel()
		awaitingRender.removeAll()
		/* The dropped jobs include whatever was going to finish the replay, so
		 the latch has to be released here rather than waiting for a completion
		 that is never going to arrive. */
		history.recovery.cancelReload()
		associatedSession?.renderAdmission.retire(view: uniqueIdentifier)
		renderScheduler.restart()
	}

	func drainRenderJobs() async {
		await history.olderPageTask?.value
		await renderScheduler.drain()
	}

	func acceptsRenderGeneration(_ generation: Int) -> Bool {
		renderScheduler.generation == generation && !terminating
	}

	private func forgetScrollback() {
		guard let associatedItem else {
			return
		}
		scrollbackMutationTask = scrollback.removeHistory(forView: associatedItem.uniqueIdentifier, forget: true)
	}

	private func resetScrollback() {
		guard let associatedItem else {
			return
		}
		scrollbackMutationTask = scrollback.removeHistory(forView: associatedItem.uniqueIdentifier, forget: false)
	}

	private func closeScrollback() {
		/* What the next launch would not read back is not kept. */
		if history.loadPolicy(firstLoad: true).includesStoredHistory == false {
			resetScrollback()
		}
	}

	func tearDown(_ reason: ChatItemTeardown) {
		guard !terminating else { return }
		if reason == .applicationTermination {
			/* Bound to a local because the log message is an autoclosure, where
			 `self.` would be required and SwiftFormat would strip it. */
			let identifier = uniqueIdentifier
			transcriptControllerLogger.debug("Preparing view controller: \(identifier, privacy: .public)")
		}
		renderScheduler.invalidate()
		terminating = true
		awaitingRender.removeAll()
		history.cancel()
		renderScheduler.stop()
		viewIsLoaded = false
		reactions.removeAll()
		redactions.removeAll()
		backingView?.clearLines()
		backingView = nil
		inlineImageLoader.cancelLoads(forView: uniqueIdentifier)
		associatedSession?.renderAdmission.retire(view: uniqueIdentifier)
		switch reason {
		case .applicationTermination: closeScrollback()
		case .permanentRemoval: forgetScrollback()
		case .preservingRemoval: break
		}
	}

	/// Whether this view still has a pipeline to submit to. A retired view, or
	/// one whose application is on its way out, silently drops every job.
	var acceptsRenderJobs: Bool {
		terminating == false && applicationState?.applicationIsTerminating != true
	}

	/** Submits one render job to this view's pipeline.

	 `render` runs off the main actor and produces the value `apply` then acts on,
	 on the main actor, in the order the jobs were submitted. The split decides
	 what each may hold: `render` may only capture what can cross
	 isolation, while `apply` is written here, on the main actor, and so may
	 capture a `ChatLine`, a caller's completion block or anything else the view
	 needs. Returning `nil` from `render` drops the job. Render outputs are
	 Sendable values; AppKit presentation is constructed only during application. */
	@discardableResult
	func enqueueRenderJob<Output: Sendable>(
		isStandalone: Bool = false,
		cost: RenderCost = .io,
		render: @escaping @Sendable @concurrent () async -> Output?,
		apply: @escaping @MainActor (Output) -> Void
	) -> Bool {
		guard acceptsRenderJobs else {
			return false
		}
		let generation = renderScheduler.generation
		let admission = associatedSession?.renderAdmission
		let ticket = admission?.submit(for: uniqueIdentifier)
		renderScheduler.submit(isStandalone: isStandalone, cost: cost) { [weak self] in
			let output = await render()
			return {
				guard let self, let output, self.acceptsRenderGeneration(generation) else {
					if let ticket {
						admission?.finish(ticket)
					}
					return
				}
				self.queueApplication(generation: generation) {
					defer {
						if let ticket {
							admission?.finish(ticket)
						}
					}
					apply(output)
				}
			}
		}
		return true
	}

	/** Queues one finished render for application.

	 The generation is checked once more where it can have moved: the queued work
	 runs after a `Task.yield`, and the check the caller made ran before it. */
	private func queueApplication(generation: Int, _ apply: @escaping @MainActor () -> Void) {
		renderScheduler.enqueue { [weak self] in
			guard let self, acceptsRenderGeneration(generation) else { return }
			apply()
		}
	}

	/// Convenience for work that has nothing to do off the main actor. It still
	/// takes its turn in the pipeline, which is what keeps it in order.
	func enqueueMainActorWork(
		isStandalone: Bool = false,
		_ work: @escaping @MainActor () -> Void
	) {
		enqueueRenderJob(isStandalone: isStandalone, render: { true }, apply: { _ in work() })
	}

	/** Snapshot of the main-actor state that rendering needs.

	 The members are only needed to find the mentions in a message, and
	 building them is a walk of the member list after every join or part: a line
	 that is not a message leaves them out, and its sender's mark is looked up
	 by the caller instead. */
	func makeRenderContext(includingMembers: Bool = true) -> TranscriptRenderContext {
		let conversation = associatedConversation
		return TranscriptRenderContext(
			inlineMediaEnabled: inlineMediaEnabledForView,
			isChannel: conversation?.isChannel == true,
			conversationName: conversation?.name ?? "",
			textPolicy: settings.current.textRules,
			members: includingMembers ? memberRenderCache.members(in: conversation) : [],
			caseMapping: associatedSession?.supportInfo.caseMapping ?? .rfc1459,
			channelPrefixes: associatedSession?.supportInfo.channelNamePrefixes ?? ["#"],
			highlightExpressions: highlightExpressions
		)
	}
}

extension TranscriptController {
	/// Empties the transcript, the history behind it and the mentions kept from
	/// it, and starts the view over from an empty store.
	func clear() {
		guard !terminating else {
			return
		}
		cancelRenderJobs()
		inlineImageLoader.cancelLoads(forView: uniqueIdentifier)
		resetScrollback()
		if let associatedConversation {
			associatedSession?.mentions?.forgetMentions(in: associatedConversation)
		}
		transcriptProjection.reset()
		transcriptSessionBoundary.reset()
		reactions.removeAll()
		highlightCursor.reset()
		lastLineStorage = nil
		history.recovery.reset()
		backingView?.clearLines()
		if let backingView {
			viewIsLoaded = false
			finishLoading(backingView)
			backingView.updateJumpToLatestVisibility()
		}
	}
}

extension TranscriptController {
	/// The row as it should be drawn now: the delivery and reaction updates
	/// that arrived after it rendered are folded in at the last moment, so a
	/// line re-applied by a replay or a theme change carries them too.
	func applyingCurrentState(to input: TranscriptRow) -> TranscriptRow {
		var line = input
		if let update = transcriptProjection.deliveryUpdates[line.lineNumber] {
			line = update.applying(to: line)
		}
		if let identifier = line.messageIdentifier {
			line.reactions = reactions.adopt(
				line.reactions, changeDates: line.reactionChangeDates,
				forMessage: identifier, caseMapping: nicknameCaseMapping
			)
		}
		/* Last, because it withdraws what the two above add. A stored line
		 that was redacted in an earlier session arrives with its type and
		 nothing else, and is drawn as the same placeholder. */
		if line.lineType == .redacted || redactions.contains(line.messageIdentifier) {
			line.redact(placeholder: Self.redactionPlaceholder)
		}
		return line
	}
}

extension TranscriptController {
	private func finishLoading(_ view: TranscriptView) {
		guard !viewIsLoaded,
		      let associatedSession,
		      let attachedWindow
		else {
			return
		}
		withExtendedLifetime((associatedSession, attachedWindow)) {
			viewIsLoaded = true
			view.setBufferLimit(bufferPolicy.hardLimit)
			view.setTextScale(attachedWindow.textSizeMultiplier)
			setTopic(associatedConversation?.topic)
			history.loadUpToNow()
		}
	}

	func transcriptViewKeyDown(_ event: NSEvent) {
		attachedWindow?.redirectKeyDown(event)
	}

	func transcriptViewReceivedDrop(withFiles filenames: [String]) {
		commandSink.sendDroppedFiles(filenames)
	}

	var transcriptViewAcceptsDroppedFiles: Bool {
		commandSink.acceptsDroppedFiles()
	}
}
