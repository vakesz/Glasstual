// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Operator commands")
struct OperatorCommandTests {
	@Test("A line reaches the wire with its text in one parameter", arguments: [
		("adchat hello there", "ADCHAT :hello there"),
		("chatops hello there", "CHATOPS :hello there"),
		("globops hello there", "GLOBOPS :hello there"),
		("locops hello there", "LOCOPS :hello there"),
		("nachat hello there", "NACHAT :hello there"),
		("wallops hello there", "WALLOPS :hello there"),
		("tempshun +bob bad words", "TEMPSHUN +bob :bad words"),
		("gline +bob 30d bad words", "GLINE +bob 30d :bad words"),
		("gline -bob", "GLINE -bob"),
	])
	func wireLine(typed: String, sent: String) {
		let session = TestServerSession()
		session.markAsLoggedIn()

		session.sendCommand(typed, completeTarget: false)

		#expect(session.sentLines as? [String] == [sent])
	}

	@Test("An operator message without text prints how it is used")
	func emptyMessage() {
		let session = TestServerSession()
		session.markAsLoggedIn()

		session.sendCommand("globops", completeTarget: false)

		let printed = session.printedLines.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(session.sentLines.count == 0)
		#expect(printed == [String(localized: .IRC.invalidSyntax(LocalCommand.globops.usage))])
	}
}
