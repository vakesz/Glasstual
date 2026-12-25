// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/** What the reader asked not to see again, and the answer they gave when they
 asked it.

 The flag and the response live beside each other in the alert suppression
 family, so both stay out of an export. Showing an alert is `Alerts`'s job;
 remembering the ones that are not shown is this one's. */
enum AlertSuppression {
	private static let suppressionPrefix = SettingsKeys.Families.alertSuppression.pattern

	/// Removes both flags and recorded responses while preserving unrelated preferences.
	static func resetAll(in defaults: UserDefaults = GlasstualUserDefaults.container) {
		for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(suppressionPrefix) {
			defaults.removeObject(forKey: key)
		}
	}

	/// Distinguishes the flag from the response recorded beside it.
	private static var responseSuffix: String {
		" -> Response"
	}

	/// Whether `response` to `request` may stand for every later run. The way
	/// out may not: a remembered Cancel would leave a command that never does
	/// anything. A notice has one button, which only acknowledges it.
	static func canRecord(_ response: AlertResponse, for request: AlertRequest) -> Bool {
		response != request.escapeButton || request.responses.count == 1
	}

	/// The button a suppressed alert answers with, or `nil` when the user has
	/// not chosen to stop seeing it.
	static func recordedResponse(fullKey: String) -> AlertResponse? {
		guard suppressionFlag(fullKey).value else {
			return nil
		}

		return suppressionResponse(fullKey).value
	}

	/// Remembers that `fullKey`'s alert is not to be shown again, and which
	/// button answered it when the checkbox was ticked.
	static func record(_ response: AlertResponse, fullKey: String) {
		suppressionFlag(fullKey).value = true
		suppressionResponse(fullKey).value = response
	}

	static func suppressionKey(withBase base: String) -> String {
		if base.hasPrefix(suppressionPrefix) {
			return base
		}

		return suppressionPrefix + base
	}

	/** The flag goes to the container, which is what the suppression family is
	 catalogued under, so an imported "do not ask again" reaches the store the
	 alert reads. */
	private static func suppressionFlag(_ fullKey: String) -> SettingsKey<Bool> {
		SettingsKey(fullKey, default: false, traits: [.unregistered, .uncatalogued])
	}

	/** Which button was pressed when the checkbox was ticked.

	 A request may confirm with any of its buttons, so the flag alone does not
	 say how to answer the next run. A flag with no answer beside it -- which only a
	 hand-edited plist holds, since `record(_:fullKey:)` writes both -- falls
	 back to the default button. */
	private static func suppressionResponse(_ fullKey: String) -> SettingsKey<AlertResponse> {
		SettingsKey(fullKey + responseSuffix, default: .default, traits: [.unregistered, .uncatalogued])
	}
}
