// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

/// The identifiers of an alert's buttons and of a question's card.
extension AccessibilityIdentifier {
	/// The identifier of an alert button, by the response it gives.
	static func alertButton(_ alert: String, _ response: AlertResponse) -> String {
		switch response {
		case .default: alertDefaultButton(alert)
		case .alternate: alertAlternateButton(alert)
		case .other: alertOtherButton(alert)
		}
	}

	/** One question's card, which is the accessibility container of its
	 title, field, hint and buttons. A question that is identified as an alert keeps
	 that identifier as a card, and its buttons keep their alert identifiers,
	 so a client finds the same control in either style. Any other card is
	 named by its number. */
	static func promptCard(_ request: AlertRequest, number: Int) -> String {
		request.accessibilityIdentifier ?? promptCard(number)
	}

	static func promptButton(_ request: AlertRequest, number: Int, response: AlertResponse) -> String {
		if let identifier = request.accessibilityIdentifier {
			return alertButton(identifier, response)
		}
		return promptButton(number, request.keyword(for: response).rawValue)
	}

	static func promptField(_ request: AlertRequest, number: Int) -> String {
		promptField(card: promptCard(request, number: number))
	}

	static func promptRemember(_ request: AlertRequest, number: Int) -> String {
		promptRemember(card: promptCard(request, number: number))
	}
}
