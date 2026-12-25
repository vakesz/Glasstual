// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import os

private let terminationScrollbackSaveTimeout: TimeInterval = 15.0

/** How far shutdown has got.

 A stage only ever moves forward once shutdown has begun, and every step
 reads the same value to decide whether its work has already been done. */
enum ApplicationTerminationStage: Int, Comparable, Sendable {
	/// Nothing has asked the application to quit.
	case running
	/// The quit confirmation is on screen and its answer decides.
	case confirming
	/// Already submitted Settings saves finish before their editors close.
	case finishingSettings
	/// Sessions are leaving IRC.
	case disconnecting
	/// The transcript files and the history store are being flushed.
	case savingLogs
	/// Accepted credential mutations finish before the application exits.
	case savingCredentials
	/// `NSApp` has been told it may quit.
	case finished

	static func < (lhs: Self, rhs: Self) -> Bool {
		lhs.rawValue < rhs.rawValue
	}
}

/** The shutdown sequence, and the state only it reads.

 Every route to quitting runs the same three steps, and each one branches on
 `stage` rather than on a flag of its own. The delegate owns one of these and
 forwards AppKit's termination callbacks to it; nothing else is shared, which
 is why the state lives here rather than as stored properties on the delegate
 that nothing else on the delegate touches. */
@MainActor
final class ApplicationTermination {
	private static let logger = Logger(
		subsystem: LogSubsystem.current,
		category: "Termination"
	)

	/// The delegate owns this controller, so the reference back is unowned. It
	/// is how the sequence reaches the window, the sessions and the menus.
	private unowned let delegate: ApplicationDelegate

	private(set) var stage: ApplicationTerminationStage = .running
	/// The writes that began before the window was taken down.
	private var earlyWrites: [Task<Void, Never>] = []
	/// The drains still running. Step three waits for all of them, or for the
	/// deadline, whichever comes first.
	private var pendingLogDrains = 0
	/// Bounds scrollback persistence, the early writes and the independent
	/// transcript-file drain.
	private var scrollbackSaveDeadline: SessionTimer?
	private var skipConfirmation = false
	/// Set once the person chose to discard unsaved Server Properties edits,
	/// so the one quit request that follows does not ask about them again.
	private var hasReviewedUnsavedServerProperties = false
	/// The quit confirmation while it is on screen. Cancelling it takes the
	/// sheet down without its answer being acted on.
	private var confirmation: Task<Void, Never>?
	private var settingsTask: Task<Void, Never>?
	private var credentialTask: Task<Void, Never>?

	private var terminatingSessionCount: UInt = 0 {
		didSet {
			if terminatingSessionCount != 0 || isTerminating == false {
				return
			}

			Task { @MainActor [weak self] in
				self?.terminatingSessionsDidFinish()
			}
		}
	}

	init(delegate: ApplicationDelegate) {
		self.delegate = delegate
	}

	private var services: AppServices {
		delegate.services
	}

	/// The questions quitting may ask first.
	private var quitConfirmation: QuitConfirmation {
		QuitConfirmation(prompts: services.prompts, serverProperties: services.serverProperties)
	}

	/// Shutdown has begun; accepted Settings saves finish before teardown.
	var isTerminating: Bool {
		stage >= .finishingSettings
	}

	// MARK: - NSApplication Terminate Procedure

	/** The answer is always `.terminateLater`: every route to shutting down
	 runs the three termination steps, and step three is what reports back to
	 NSApp. */
	func applicationShouldTerminate() -> NSApplication.TerminateReply {
		let hasReviewedUnsavedEdits = hasReviewedUnsavedServerProperties
		hasReviewedUnsavedServerProperties = false
		/* The power-off that set it asked for this one request. Left set after
		 a step one that was abandoned, it would skip the reviews and the
		 confirmation of every later quit. */
		let skipsConfirmation = skipConfirmation
		skipConfirmation = false
		if isTerminating {
			Self.logger.debug("Termination is already in progress")
		} else if stage == .confirming {
			/* The machine powering off cannot wait for a question the reader may
			 never come back to answer. */
			if skipsConfirmation {
				Self.logger.debug("Termination can no longer wait for the confirmation")
				confirmation?.cancel()
				confirmation = nil
				stage = .running
				performStepOne()
			} else {
				Self.logger.debug("Termination confirmation is already on screen")
			}
		} else if skipsConfirmation == false, hasReviewedUnsavedEdits == false,
		          case let edited = services.serverProperties.editorsWithUnsavedChanges, edited.isEmpty == false
		{
			presentUnsavedChangesReview(of: edited)
		} else if skipsConfirmation
			|| SettingsKeys.Connection.confirmQuit.value == false
			|| delegate.chatSession.sessions.contains(where: { $0.isConnecting || $0.isConnected }) == false
		{
			performStepOne()
		} else {
			presentConfirmation()
		}

		return .terminateLater
	}

	/** The answer reports to NSApp and begins termination itself.

	 Sheets stack, so a second ⌘Q while this one is up would queue a second
	 sheet and run both completions: two shutdowns, or a cancel answered on top
	 of one already in flight. The stage is what keeps the second request from
	 asking again. */
	private func presentConfirmation() {
		stage = .confirming
		let window = delegate.mainWindow

		confirmation = Task { [weak self, questions = quitConfirmation] in
			let quits = await questions.confirmsQuitting(in: window)
			/* A request that could not wait cancelled this task. It took the
			 sheet down and began termination itself. */
			guard Task.isCancelled == false, let self else { return }
			confirmation = nil
			stage = .running

			Self.logger.debug("Perform termination: \(quits)")

			if quits == false {
				NSApp.reply(toApplicationShouldTerminate: false)
				return
			}

			performStepOne()
		}
	}

	/// Asks about Server Properties edits nothing has saved, and quits again
	/// once every one of them is settled.
	private func presentUnsavedChangesReview(of edited: [ServerPropertiesEditor]) {
		stage = .confirming

		confirmation = Task { [weak self, questions = quitConfirmation] in
			let resolved = await questions.resolvesUnsavedChanges(in: edited)
			guard Task.isCancelled == false, let self else { return }
			confirmation = nil
			stage = .running
			NSApp.reply(toApplicationShouldTerminate: false)
			guard resolved else { return }
			hasReviewedUnsavedServerProperties = true
			NSApp.terminate(nil)
		}
	}

	/** Quit without arguing about it — the machine is powering off.

	 All this path skips is the confirmation sheet, and one already on screen
	 comes down instead of holding termination up. The stage belongs to step
	 one, which still lets every session leave IRC and writes the scrollback. */
	func terminateGracefully() {
		skipConfirmation = true

		NSApp.terminate(nil)
	}

	/// One session has left IRC. Step three runs once the last of them reports in.
	func noteSessionDidFinishTerminating() {
		/* A session that reports in more than once must not trap the subtraction
		 on an unsigned count. */
		guard terminatingSessionCount > 0 else {
			return
		}

		terminatingSessionCount -= 1
	}

	// MARK: - The three steps

	func performStepOne() {
		/* Nothing may run the teardown twice. A second pass re-seeds
		 `terminatingSessionCount` while the first round's sessions are still
		 reporting in. */
		guard isTerminating == false else {
			Self.logger.debug("Step one skipped; termination is already in progress")
			return
		}
		stage = .finishingSettings
		services.settingsEditing.finishEditing()
		services.connectionRequests.cancelPendingRequests()
		var acceptedSaves = services.settingsSaves.waitForSaves()
		settingsTask = Task { @MainActor [weak self] in
			while true {
				let saved = await acceptedSaves.value
				guard let self else { return }
				guard saved else {
					settingsTask = nil
					stage = .running
					NSApp.reply(toApplicationShouldTerminate: false)
					return
				}
				if services.settingsSaves.hasPendingSaves {
					acceptedSaves = services.settingsSaves.waitForSaves()
					continue
				}
				settingsTask = nil
				beginTeardown()
				return
			}
		}
	}

	private func beginTeardown() {
		guard stage == .finishingSettings else { return }
		Self.logger.debug("Step one entry")

		stage = .disconnecting

		services.appearance.prepareForApplicationTermination()

		takeDown(delegate.mainWindow)

		/* The application keeps its delegate here. Without one, AppKit answers
		 a second quit request, such as another ⌘Q, the Dock's Quit or a
		 logout, with an immediate exit, before step three has saved the chat
		 session and drained the logs. `applicationShouldTerminate` answers the
		 request instead and leaves this shutdown alone. */

		Self.logger.debug("Cancelling lifecycle notification subscriptions")
		delegate.notifications.cancelAll()

		Self.logger.debug("Removing the URL event handler")
		NSAppleEventManager.shared().removeEventHandler(
			forEventClass: AEEventClass(kInternetEventClass),
			andEventID: AEEventID(kAEGetURL)
		)

		Self.logger.debug("Stopping the network path monitor")
		delegate.stopWatchingNetworkPath()

		services.menuController?.prepareForApplicationTermination()

		performStepTwo()
	}

	/** Starts writing what only the open window holds and removing the copies it
	 made, then takes it down.

	 In that order: a window that is down has no conversation open, and what was
	 typed would belong to none. */
	func takeDown(_ window: MainWindow) {
		earlyWrites = [
			window.inputDrafts.finishForTermination(),
			window.uploads.finishForTermination(),
		].compactMap(\.self)
		window.prepareForApplicationTermination()
	}

	/// Returns once everything ``takeDown(_:)`` started is done.
	func finishEarlyWrites() async {
		for write in earlyWrites {
			await write.value
		}
	}

	private func performStepTwo() {
		guard isTerminating else {
			return
		}

		Self.logger.debug("Step two entry")

		/* We want certain things to 100% happen before the app completely closes.
		 Notable actions: gracefully leaving IRC, flushing the scrollback, etc.
		 Each session decrements -terminatingSessionCount once it has finished and
		 the setter continues with step three once the count reaches zero and the
		 scrollback has been written and transcript files drained. With no sessions,
		 assigning zero here continues immediately. */
		terminatingSessionCount = delegate.chatSession.sessionCount

		delegate.chatSession.prepareForApplicationTermination()
	}

	private func terminatingSessionsDidFinish() {
		guard stage == .disconnecting else {
			return
		}

		stage = .savingLogs
		// One per drain below: the mentions and early writes, the transcript files and the scrollback store.
		pendingLogDrains = 3

		Self.logger.debug("All sessions finished; saving history and draining transcript files")

		// Do not await a blocked disk operation in a task group: cancellation cannot
		// interrupt fsync, and the group would still wait for its child to return.
		scrollbackSaveDeadline = SessionTimer.once(after: terminationScrollbackSaveTimeout) { [weak self] in
			guard let self else { return }
			Self.logger.error("Log shutdown deadline expired; pending log data may be lost")
			finishLogDrains()
		}

		Task { [weak self, mentions = services.mentions] in
			await mentions.flush()
			await self?.finishEarlyWrites()
			self?.logDrainDidFinish()
		}

		services.fileLogAlerts.stop()
		services.chatServices.fileLogs.finish { [weak self] succeeded in
			guard let self else { return }
			if !succeeded {
				Self.logger.error("Transcript drain completed with file errors; some log data was not saved")
			}
			logDrainDidFinish()
		}

		services.scrollback.prepareForApplicationTermination { [weak self] in
			self?.logDrainDidFinish()
		}
	}

	private func logDrainDidFinish() {
		guard stage == .savingLogs, pendingLogDrains > 0 else { return }
		pendingLogDrains -= 1
		guard pendingLogDrains == 0 else { return }
		finishLogDrains()
	}

	/// Runs step three once, whether every drain reported in or the deadline
	/// expired first.
	private func finishLogDrains() {
		guard stage == .savingLogs else { return }
		scrollbackSaveDeadline?.stop()
		scrollbackSaveDeadline = nil
		stage = .savingCredentials
		let credentials = services.chatServices.credentialPersistence
		let prompts = services.prompts
		credentialTask = Task { @MainActor [weak self] in
			await credentials.finishForTermination {
				await KeychainAlerts.confirmTerminationRetry($0, through: prompts)
			}
			guard let self else { return }
			credentialTask = nil
			performStepThree()
		}
	}

	private func performStepThree() {
		Self.logger.debug("Step three entry")
		// A field may have changed while asynchronous shutdown work was pending.
		services.settingsEditing.finishEditing()

		stage = .finished

		Self.logger.debug("Saving the chat session")
		delegate.chatSession.save()

		EndToEndRunState.removeIfRequested()

		Self.logger.debug("Terminate")
		NSApp.reply(toApplicationShouldTerminate: true)
	}
}

extension ApplicationDelegate {
	func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
		termination.applicationShouldTerminate()
	}

	/// Quit without arguing about it — the machine is powering off.
	func terminateGracefully() {
		termination.terminateGracefully()
	}
}

/// The application state the IRC layer branches on, behind a seam so that the
/// connection code does not name the application controller.
extension ApplicationDelegate: ApplicationStatePresenting {
	func noteSessionDidFinishTerminating() {
		termination.noteSessionDidFinishTerminating()
	}
}
