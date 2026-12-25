// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

@MainActor
@Suite("File Transfers settings pane", .serialized)
struct FileTransfersPaneTests {
	@Test("The manual address is only stored when it is one, and an empty field clears it")
	func manualAddress() {
		let key = SettingsKeys.FileTransfers.manuallyEnteredIPAddress
		let previous = key.storedValue
		defer { key.storedValue = previous }
		key.value = "93.184.216.34"
		let field = FileTransfersPane.manualAddress(in: .shared)

		#expect(field.write("192.168.1") == false)
		#expect(key.value == "93.184.216.34")
		#expect(field.write(" 2606:2800:220:1::1 "))
		#expect(key.value == "2606:2800:220:1::1")
		#expect(field.text() == "2606:2800:220:1::1")
		#expect(field.write(""))
		#expect(key.value.isEmpty)
	}
}
