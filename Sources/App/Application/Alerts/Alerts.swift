// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import AppKit
import CocoaExtensions
import Foundation
import SwiftUI

/// Showing an alert, and skipping the ones the reader asked not to see again.
/// Where an alert is drawn is `SystemAlertPresenter`'s question; what has been
/// suppressed is `AlertSuppression`'s. A question that may also appear in the
/// conversation is asked through ``ask(_:about:)``, which routes it.
enum Alerts {
	/// Whether the alert has to be shown, or the answer a previous run recorded.
	enum PreparedAlert {
		case show(AlertRequest, suppressionKey: String?)
		case suppressed(AlertResponse)
	}

	/// Shows `request` and reports what the user chose. A request whose
	/// suppression key was already recorded is not shown at all; it repeats the
	/// button the user pressed the last time they saw it, so ticking the
	/// checkbox on a "No" keeps answering "No".
	@MainActor
	@discardableResult
	static func run(
		_ request: AlertRequest,
		on presentation: AlertPresentation,
		using presenter: any AlertPresenter = SystemAlertPresenter()
	) async -> AlertOutcome {
		guard !Task.isCancelled else {
			return AlertOutcome(response: request.escapeButton, isSuppressed: false)
		}
		switch prepare(request) {
		case let .suppressed(response):
			return AlertOutcome(response: response, isSuppressed: true)
		case let .show(prepared, suppressionKey):
			let result = await presenter.present(prepared, in: presentation)
			return finish(result, suppressionKey: suppressionKey)
		}
	}

	@MainActor
	static func prepare(_ request: AlertRequest) -> PreparedAlert {
		var request = request

		guard let baseKey = request.suppressionKey else {
			return .show(request, suppressionKey: nil)
		}

		let resolvedKey = AlertSuppression.suppressionKey(withBase: baseKey)

		if let recorded = AlertSuppression.recordedResponse(fullKey: resolvedKey) {
			return .suppressed(recorded)
		}

		request.suppressionKey = resolvedKey

		if request.suppressionText?.isEmpty != false {
			request.suppressionText = PromptStrings.Alert.doNotAskAgain
		}

		return .show(request, suppressionKey: resolvedKey)
	}

	@MainActor
	private static func finish(_ result: AlertPresenterResult, suppressionKey: String?) -> AlertOutcome {
		if result.suppressionChecked, let suppressionKey {
			AlertSuppression.record(result.response, fullKey: suppressionKey)
		}

		return AlertOutcome(response: result.response, isSuppressed: result.suppressionChecked)
	}

	/// Records a "Don't ask again" an answer came back with, in either form.
	@MainActor
	static func finish(_ answer: PromptAnswer, suppressionKey: String?) -> PromptAnswer {
		if answer.outcome.isSuppressed, let suppressionKey {
			AlertSuppression.record(answer.response, fullKey: suppressionKey)
		}
		return answer
	}
}

extension Alerts {
	/// Asks `request` as an alert or in the conversation, whichever the reader
	/// chose and `scope` allows.
	static func ask(_ request: AlertRequest, about scope: PromptScope) async -> PromptAnswer {
		await AppServices.prompts.ask(request, about: scope)
	}

	/// Asks from a synchronous action and delivers the answer on the main actor.
	static func present(
		_ request: AlertRequest,
		about scope: PromptScope,
		completion: (@MainActor (PromptAnswer) -> Void)? = nil
	) {
		Task { @MainActor in
			let answer = await ask(request, about: scope)
			completion?(answer)
		}
	}
}

extension Alerts {
	/// Presents a request from a synchronous action and delivers its answer on the main actor.
	static func present(
		_ request: AlertRequest,
		on presentation: AlertPresentation = .mainWindow,
		completion: AlertCompletion? = nil
	) {
		Task { @MainActor in
			let outcome = await run(request, on: presentation)
			completion?(outcome)
		}
	}
}

// MARK: - Credential failures

/// Shared, stateless presentation for credential failures in editors and at
/// shutdown. The persistence service receives its presenter from the application.
enum KeychainAlerts {
	static func terminationFailureAlert(_ error: any Error) -> AlertRequest {
		AlertRequest(
			title: String(localized: .Prompts.keychainSaveFailedTitle),
			body: error.localizedDescription + "\n\n" + String(localized: .Prompts.keychainQuitSaveFailedBody),
			defaultButton: String(localized: .Prompts.keychainRetrySave),
			alternateButton: String(localized: .Prompts.keychainQuitWithoutSaving),
			cancelButton: .default
		)
	}

	static func confirmTerminationRetry(_ error: any Error) async -> Bool {
		await Alerts.run(terminationFailureAlert(error), on: .mainWindow).response == .default
	}

	static func failureAlert(_ error: any Error, canRetry: Bool) -> AlertRequest {
		AlertRequest(
			title: String(localized: .Prompts.keychainSaveFailedTitle),
			body: error.localizedDescription,
			defaultButton: canRetry ? String(localized: .Prompts.keychainRetrySave) : PromptStrings.Action.confirmation,
			alternateButton: canRetry ? PromptStrings.Action.cancel : nil,
			otherButton: nil,
			cancelButton: canRetry ? .alternate : .default
		)
	}

	/// Says a credential could not be saved. `scope` is where the save was
	/// asked for: an editor answers inside itself, a save the application made
	/// on its own wherever the reader is.
	static func showFailure(_ error: any Error, about scope: PromptScope = .guiSurface, retry: (() -> Void)? = nil) {
		var request = failureAlert(error, canRetry: retry != nil)
		if retry != nil {
			request.keywords = [.default: .retry, .alternate: .cancel]
		}
		Alerts.present(request, about: scope) { answer in
			if answer.response == .default {
				retry?()
			}
		}
	}
}

// MARK: - Transcript logging failures

/// Telling the user that transcript logging stopped because the disk filled up.
/// The file sink reports the condition; deciding to interrupt anyone about it,
/// and drawing the alert, happens here.
enum FileLogAlerts {
	private static var noSpaceAlert = FileLogAlertThrottle()
	private static var folderAlert = FileLogAlertThrottle()

	static func report(_ failure: FileLogFailure, at now: Date = Date()) {
		guard !FileLogger.isTerminating else { return }
		switch failure {
		case .outOfSpace: reportNoSpace(at: now)
		case .folderUnavailable: reportUnavailableFolder(at: now)
		}
	}

	private static func reportNoSpace(at now: Date) {
		guard noSpaceAlert.begin(at: now) else { return }
		Alerts.present(AlertRequest(
			title: PromptStrings.Logging.disabledForLowStorageTitle,
			body: PromptStrings.Logging.resumeAfterLowStorageBody,
			defaultButton: PromptStrings.Action.confirmation
		), about: PromptScope(origin: .application, revealsMainWindow: false)) { _ in
			noSpaceAlert.dismiss()
		}
	}

	/// Launch and the first line written both find a missing folder; the
	/// throttle they share makes that one alert.
	private static func reportUnavailableFolder(at now: Date) {
		guard SettingsKeys.Logging.logToDisk.value, folderAlert.begin(at: now) else { return }
		Alerts.present(AlertRequest(
			title: PromptStrings.Logging.staleLocationTitle,
			body: PromptStrings.Logging.staleLocationBody,
			defaultButton: PromptStrings.Action.confirmation
		), on: .anyVisibleWindow) { _ in
			folderAlert.dismiss()
		}
	}
}

/** How often one kind of logging alert may be raised.

 One alert at a time, and one every five minutes at most: a full disk fails
 every write, and the user is told once rather than once per line. */
nonisolated struct FileLogAlertThrottle {
	private var visible = false
	private var lastAlert: Date?

	mutating func begin(at now: Date) -> Bool {
		guard !visible else { return false }
		if let lastAlert, now.timeIntervalSince(lastAlert) < 300 {
			return false
		}
		lastAlert = now
		visible = true
		return true
	}

	mutating func dismiss() {
		visible = false
	}
}

/// Where an alert appears.
@MainActor
enum AlertPresentation: Equatable {
	/// A state-driven sheet on the application's main window. Reveals the
	/// installed window when it is closed, minimised or hidden. Before a
	/// window is installed, the alert runs application modal instead.
	case mainWindow
	/// A sheet on the main window, or on any other visible window. Reveals the
	/// installed main window when none is visible. During launch and migration
	/// no window exists yet, and the alert runs application modal instead.
	case anyVisibleWindow
	/// A sheet on `window`, the one the question is about, while it is on
	/// screen; otherwise as ``anyVisibleWindow``.
	case window(NSWindow)
}

extension AlertPresentation {
	/// Whether the alert falls back to the main window: in the unit-test host,
	/// which never shows it, such an alert answers with its way out instead of
	/// running a blocking modal.
	var waitsForMainWindow: Bool {
		switch self {
		case .mainWindow: true
		case .anyVisibleWindow: false
		case let .window(window): window.isVisible == false
		}
	}
}

/// The presentation half of showing an alert: put it on screen, run it, report
/// the button and whether the suppression checkbox ended up ticked. Injected so
/// `Alerts`'s suppression policy is testable on its own.
@MainActor
protocol AlertPresenter {
	func present(_ request: AlertRequest, in presentation: AlertPresentation) async -> AlertPresenterResult
}

nonisolated struct AlertPresenterResult: Equatable, Sendable {
	let response: AlertResponse
	let suppressionChecked: Bool
	/// What was typed into the alert's field, for a request with one.
	var text: String?

	init(response: AlertResponse, suppressionChecked: Bool, text: String? = nil) {
		self.response = response
		self.suppressionChecked = suppressionChecked
		self.text = text
	}
}

/** The window a shared alert hangs its sheet from.

 A static that names a live object: `Application/` installs the main window as
 it builds it and everything else only reads it, which is why the setter is not
 open. `nil` before that window exists, which is when an alert runs application
 modal instead.

 An `NSWindow` rather than the main-window type, because a window is all an
 alert asks of it: whether it is on screen, and what sheet it is already
 showing. */
@MainActor
enum SheetPresentation {
	private(set) weak static var hostWindow: NSWindow?

	/// Called once, from the application delegate, as the main window is built.
	static func install(_ window: NSWindow) {
		hostWindow = window
	}
}

/// Where one question appears.
nonisolated enum PromptRoute: Equatable, Sendable {
	/// As an alert. `revealsMainWindow` brings a hidden main window forward
	/// for it, which only a question the reader just raised does.
	case dialog(revealsMainWindow: Bool)
	/// In the conversation of the chat item with this identifier.
	case inline(itemID: String)

	var itemID: String? {
		if case let .inline(itemID) = self {
			return itemID
		}
		return nil
	}
}

/** Which of the two forms a question takes.

 | Rule | Condition | Route |
 | --- | --- | --- |
 | R1 | the reader chose dialogs | dialog |
 | R2 | the question needs what only a dialog shows | dialog |
 | R3 | it was raised inside a sheet, a window or Settings | dialog |
 | R4 | there is no conversation to show it in | dialog |
 | R5 | otherwise | the conversation |

 Decided when the question is asked, so changing the setting moves the next
 question and never one already showing. */
nonisolated enum PromptRouting {
	static func route(
		style: InteractionStyle,
		allowsInline: Bool,
		origin: PromptOrigin,
		anchor itemID: String?,
		revealsMainWindow: Bool
	) -> PromptRoute {
		let dialog = PromptRoute.dialog(revealsMainWindow: revealsMainWindow)
		guard style == .conversation, allowsInline, origin != .guiSurface, let itemID else {
			return dialog
		}
		return .inline(itemID: itemID)
	}
}
