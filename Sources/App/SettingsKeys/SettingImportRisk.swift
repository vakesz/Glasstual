// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The value of a setting that widens what Glasstual trusts or does by itself,
/// and what an import preview says when a file would bring it in.
nonisolated struct SettingImportRisk: Sendable {
	let value: PropertyListValue
	let warning: LocalizedStringResource

	static func becomes(_ value: PropertyListValue, warning: LocalizedStringResource) -> Self {
		Self(value: value, warning: warning)
	}

	/// Whether going from one effective value to another brings the risk in.
	func isIntroduced(from current: PropertyListValue?, to result: PropertyListValue?) -> Bool {
		result == value && current != value
	}
}
