// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Telling the user that transcript logging stopped, because the disk filled
/// up or the folder cannot be reached. The file sink reports the condition;
/// deciding to interrupt anyone about it, and drawing the alert, happens here.
@MainActor
final class FileLogAlerts {
	private let prompts: PromptRouter
	private var noSpaceAlert = FileLogAlertThrottle()
	private var folderAlert = FileLogAlertThrottle()
	private var isStopped = false

	init(prompts: PromptRouter) {
		self.prompts = prompts
	}

	/// Raises nothing more. Called when the files are flushed for the last time.
	func stop() {
		isStopped = true
	}

	func report(_ failure: FileLogFailure, at now: Date = Date()) {
		guard isStopped == false else { return }
		switch failure {
		case .outOfSpace: reportNoSpace(at: now)
		case .folderUnavailable: reportUnavailableFolder(at: now)
		}
	}

	private func reportNoSpace(at now: Date) {
		guard noSpaceAlert.begin(at: now) else { return }
		prompts.present(AlertRequest(
			title: PromptStrings.Logging.disabledForLowStorageTitle,
			body: PromptStrings.Logging.resumeAfterLowStorageBody,
			defaultButton: PromptStrings.Action.confirmation
		), about: PromptScope(origin: .application, revealsMainWindow: false)) { _ in
			self.noSpaceAlert.dismiss()
		}
	}

	/// Launch and the first line written both find a missing folder; the
	/// throttle they share makes that one alert.
	private func reportUnavailableFolder(at now: Date) {
		guard SettingsKeys.Logging.logToDisk.value, folderAlert.begin(at: now) else { return }
		prompts.present(AlertRequest(
			title: PromptStrings.Logging.staleLocationTitle,
			body: PromptStrings.Logging.staleLocationBody,
			defaultButton: PromptStrings.Action.confirmation
		), on: .anyVisibleWindow) { _ in
			self.folderAlert.dismiss()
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
