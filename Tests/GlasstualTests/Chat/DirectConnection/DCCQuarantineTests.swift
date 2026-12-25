// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CoreServices
import Foundation
@testable import Glasstual
import Testing

@Suite("DCC quarantine")
struct DCCQuarantineTests {
	@Test("A received file is marked as a download this app made")
	func appliesToFile() throws {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try Data("x".utf8).write(to: url)
		defer { try? FileManager.default.removeItem(at: url) }

		#expect(DCCQuarantine.apply(to: url))
		let stored = try url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
		#expect(stored?[kLSQuarantineAgentNameKey as String] as? String == "Glasstual")
	}

	@Test("A missing file reports failure instead of throwing")
	func missingFile() {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		#expect(DCCQuarantine.apply(to: url) == false)
	}
}
