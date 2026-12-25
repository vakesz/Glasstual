// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Alert suppression", .serialized)
struct AlertSuppressionTests {
	@Test("Reset removes suppression flags and responses without changing other settings")
	func resetRemovesOnlySuppressionValues() throws {
		let suite = "AlertSuppressionTests.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let key = AlertSuppression.suppressionKey(withBase: "confirmation")
		defaults.set(true, forKey: key)
		defaults.set(AlertResponse.alternate.rawValue, forKey: key + " -> Response")
		defaults.set("keep", forKey: "unrelated")

		AlertSuppression.resetAll(in: defaults)

		#expect(defaults.object(forKey: key) == nil)
		#expect(defaults.object(forKey: key + " -> Response") == nil)
		#expect(defaults.string(forKey: "unrelated") == "keep")
	}
}
