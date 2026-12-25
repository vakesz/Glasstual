// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Skipping the questions the reader asked not to see again, for
/// ``PromptRouter``, through which every question is asked. Where an alert is
/// drawn is `SystemAlertPresenter`'s question; what has been suppressed is
/// `AlertSuppression`'s.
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
