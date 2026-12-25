// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Asking the reader something, and skipping the questions they asked not to
/// see again. Every question goes through ``PromptRouter``. Where an alert is
/// drawn is `SystemAlertPresenter`'s question; what has been suppressed is
/// `AlertSuppression`'s. A question that may also appear in the conversation
/// is asked through ``ask(_:about:)``, which routes it.
enum Alerts {
	/// Whether the alert has to be shown, or the answer a previous run recorded.
	enum PreparedAlert {
		case show(AlertRequest, suppressionKey: String?)
		case suppressed(AlertResponse)
	}

	/// A recorded answer that did not confirm `request` is ignored, so the
	/// reader is asked again.
	@MainActor
	static func prepare(_ request: AlertRequest) -> PreparedAlert {
		var request = request

		guard let baseKey = request.suppressionKey else {
			return .show(request, suppressionKey: nil)
		}

		let resolvedKey = AlertSuppression.suppressionKey(withBase: baseKey)

		if let recorded = AlertSuppression.recordedResponse(fullKey: resolvedKey),
		   AlertSuppression.canRecord(recorded, for: request)
		{
			return .suppressed(recorded)
		}

		request.suppressionKey = resolvedKey

		if request.suppressionText?.isEmpty != false {
			request.suppressionText = PromptStrings.Alert.doNotAskAgain
		}

		return .show(request, suppressionKey: resolvedKey)
	}

	/// Records the "Don't ask again" `answer` came back with, in either form.
	/// The answer is reported as suppressed only when it was recorded.
	@MainActor
	static func finish(_ answer: PromptAnswer, to request: AlertRequest, suppressionKey: String?) -> PromptAnswer {
		guard answer.outcome.isSuppressed else { return answer }
		guard let suppressionKey, AlertSuppression.canRecord(answer.response, for: request) else {
			return PromptAnswer(
				outcome: AlertOutcome(response: answer.response, isSuppressed: false),
				text: answer.text
			)
		}
		AlertSuppression.record(answer.response, fullKey: suppressionKey)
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
	/// Shows `request` as an alert where `presentation` says and reports what
	/// the user chose. A request whose suppression key was already recorded is
	/// not shown at all; it repeats the button that confirmed it.
	@discardableResult
	static func run(_ request: AlertRequest, on presentation: AlertPresentation) async -> AlertOutcome {
		await AppServices.prompts.ask(request, on: presentation).outcome
	}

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
