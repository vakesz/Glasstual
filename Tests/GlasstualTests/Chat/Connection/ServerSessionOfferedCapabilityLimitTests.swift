// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
struct ServerSessionOfferedCapabilityLimitTests {
	/// Only a final, non-`*` `CAP LS` cleared the table, so a server sending
	/// nothing but continuations grew it for as long as it stayed connected.
	@Test
	func continuedCapabilityListsPastTheLimitEndNegotiation() throws {
		let session = TestServerSession()
		let perLine = 32
		let lines = (CapabilityNegotiationState.maximumOfferedCapabilities / perLine) + 1

		for line in 0 ..< lines {
			let names = (0 ..< perLine).map { "cap-\(line)-\($0)" }.joined(separator: " ")
			let message = try #require(Message(line: "CAP * LS * :\(names)", on: session))

			session.handleCapabilityOrAuthenticationRequest(message)
		}

		#expect(session.capabilityNegotiation.offeredCapabilities.isEmpty)
		#expect(session.sentCapabilityCommands.contains("END"))
	}
}
