// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// One message the transfer workflow is waiting to have acknowledged.
struct SettingsTransferMessage: Equatable {
	let title: String
	let body: String
}

/// What a completed transfer has to say for itself.
enum SettingsTransferOutcome {
	case imported(SettingsTransferResult)
	case exported

	var summary: String {
		switch self {
		case let .imported(result): result.summary
		case .exported: String(localized: .SettingsTransfer.exportSucceeded)
		}
	}
}

/** Where the one transfer workflow has got to.

 Everything the presentation reads — whether a sheet is up, whether the window
 is busy, which alert to show — is derived from this one value, so there is no
 pair of flags that can disagree about what is happening. */
enum SettingsTransferState {
	/// Nothing in flight and nothing waiting to be acknowledged.
	case idle
	/// Reading and planning a file, or encoding an export. The workflow has
	/// nothing of its own on screen yet.
	case preparing
	/// The encoded export is waiting for its Save panel to finish.
	case exporting(Data)
	/// A prepared plan on screen, waiting for the user to accept or cancel it.
	case previewing(SettingsTransferPreview)
	/// The accepted plan is being applied. The preview stays up, disabled.
	case committing(SettingsTransferPreview)
	/// A transfer finished and its summary is waiting to be acknowledged.
	case finished(SettingsTransferOutcome)
	/** Something stopped the workflow.

	 A commit that failed keeps its preview, so the message can be answered in
	 the sheet without losing the prepared plan. */
	case failed(message: String, preview: SettingsTransferPreview?)
}
