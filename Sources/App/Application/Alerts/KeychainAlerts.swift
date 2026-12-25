// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Shared, stateless presentation for credential failures in editors and at
/// shutdown, asked through the router the caller hands over.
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

	static func confirmTerminationRetry(_ error: any Error, through prompts: PromptRouter) async -> Bool {
		await prompts.ask(terminationFailureAlert(error), on: .mainWindow).response == .default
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
	static func showFailure(
		_ error: any Error,
		about scope: PromptScope = .guiSurface,
		through prompts: PromptRouter,
		retry: (() -> Void)? = nil
	) {
		var request = failureAlert(error, canRetry: retry != nil)
		if retry != nil {
			request.keywords = [.default: .retry, .alternate: .cancel]
		}
		prompts.present(request, about: scope) { answer in
			if answer.response == .default {
				retry?()
			}
		}
	}
}
