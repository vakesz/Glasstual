// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

nonisolated enum SettingsTransferMode: String, CaseIterable, Sendable {
	case merge
	case restore
}

struct SettingsTransferPreview: Identifiable {
	let id = UUID()
	let filename: String
	let archive: SettingsArchive
	let current: SettingsArchive
	/** One plan per mode the file can be applied in.

	 A mode with no plan is one this file cannot be applied in, which is what
	 makes its segment unavailable; the preview counts come from the plan the
	 selected mode has. Nothing else needs to ask the archive again. */
	private let plans: [SettingsTransferMode: SettingsTransferPlan]
	var mode = SettingsTransferMode.merge

	init(
		filename: String,
		archive: SettingsArchive,
		current: SettingsArchive,
		plans: [SettingsTransferMode: SettingsTransferPlan]
	) {
		self.filename = filename
		self.archive = archive
		self.current = current
		self.plans = plans
		mode = plans[.merge] == nil ? .restore : .merge
	}

	func supports(_ mode: SettingsTransferMode) -> Bool {
		plans[mode] != nil
	}

	/// The plan for the selected mode, or `nil` when the file cannot be applied
	/// that way.
	var plan: SettingsTransferPlan? {
		plans[mode]
	}

	/** Whether Return applies the file.

	 Restore replaces the whole configuration -- it resets every setting the
	 file leaves out and removes every server it does not list -- and a file
	 that adds commands or trusted schemes needs reading before it is
	 accepted, so Return does neither. Only a Merge with nothing to review,
	 which writes just the settings and servers the file carries, is bound to
	 the default action. */
	var commitIsDefaultAction: Bool {
		mode == .merge && plan?.riskyChanges.isEmpty == true
	}
}

enum SettingsTransferHost {
	case mainWindow, settings
}

/// Where a transfer finds the servers it exports and replaces.
enum SettingsTransferSessionSource {
	/// The running application's, which is told once an import replaced them.
	case application(SettingsTransferApplication)
	case stored
	case chatSession(ChatSession)
}

/// The running application as a transfer sees it.
@MainActor
struct SettingsTransferApplication {
	let chatSession: () -> ChatSession?
	let isTerminating: () -> Bool
	/// Makes the application act on the settings with these keys.
	let reload: (_ changedKeys: [String]) -> Void
}

nonisolated struct SettingsTransferResult: Sendable {
	let changedSettings: Int
	let addedSessions: Int
	let updatedSessions: Int
	let removedSessions: Int
	let ignoredKeys: Int
	let backup: SettingsRecoveryBackup

	var summary: String {
		String(localized: .SettingsTransfer.configurationImportedSettingsChanged(
			changedSettings, addedSessions, updatedSessions, removedSessions, ignoredKeys
		))
	}
}
