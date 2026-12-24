// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
struct ServerSessionSASLPayloadLimitTests {
	/// `sasl.incomingPayload` grew 400 characters per AUTHENTICATE with no
	/// ceiling, so a server could grow it until the process died.
	@Test
	func oversizedSASLPayloadsAbortNegotiation() throws {
		let session = TestServerSession()
		session.enableCapability(.isInSASLNegotiation)

		let chunk = String(repeating: "A", count: 400)
		let chunksBeforeOverflow = SASLPolicy.maximumPayloadLength / 400

		for _ in 0 ..< chunksBeforeOverflow {
			let message = try #require(Message(line: "AUTHENTICATE \(chunk)", on: session))
			session.handleCapabilityOrAuthenticationRequest(message)
		}

		#expect(session.sasl.incomingPayload?.count == chunksBeforeOverflow * 400)

		let overflow = try #require(Message(line: "AUTHENTICATE \(chunk)", on: session))
		session.handleCapabilityOrAuthenticationRequest(overflow)

		#expect(session.sasl.incomingPayload == nil)
	}
}
