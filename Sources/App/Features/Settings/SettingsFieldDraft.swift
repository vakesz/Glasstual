// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Provides the stored text and a write operation that reports validation success.
/// The write result distinguishes rejected input from accepted normalization, such as `08` to `8`.
struct SettingsFieldValue {
	let text: () -> String
	let write: (String) -> Bool
	/// Says why `write` refused a text, for the field to show under itself.
	var rejection: (String) -> LocalizedStringResource? = { _ in nil }
}

/// Holds uncommitted text and the result of the last validation attempt.
struct SettingsFieldDraft {
	let identifier = UUID()
	private var edited: String?
	/// The last text that was refused, until another entry replaces it.
	private(set) var rejectedText: String?

	var wasRejected: Bool {
		rejectedText != nil
	}

	/// Shows the draft until completion, then the current stored value.
	func displayed(_ stored: String) -> String {
		edited ?? stored
	}

	mutating func edit(_ newValue: String) {
		edited = newValue
	}

	mutating func commit(to value: SettingsFieldValue) {
		guard let submitted = edited else { return }

		edited = nil
		rejectedText = value.write(submitted) ? nil : submitted
	}

	/// Choosing a preset replaces an unfinished entry before writing it, so
	/// a later Return or focus loss cannot submit the discarded text.
	mutating func choose(_ preset: String, for value: SettingsFieldValue) {
		edited = preset
		commit(to: value)
	}
}
