// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
struct ServerSessionSASLPayloadLimitTests {
	/// The payload grows 400 characters per AUTHENTICATE, and only this ceiling
	/// keeps a server from growing it without end.
	@Test
	func oversizedSASLPayloadsAbortNegotiation() throws {
		let session = TestServerSession(configDictionary: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		#expect(session.sasl.selectMechanism(fromOffered: ["PLAIN"]))
		#expect(session.sasl.startExchange())

		let chunk = String(repeating: "A", count: 400)
		let chunksBeforeOverflow = SASLPolicy.maximumPayloadLength / 400

		for _ in 0 ..< chunksBeforeOverflow {
			let message = try #require(Message(line: "AUTHENTICATE \(chunk)", on: session))
			session.handleCapabilityOrAuthenticationRequest(message)
		}

		#expect(session.sasl.exchange?.incomingPayload?.count == chunksBeforeOverflow * 400)

		let overflow = try #require(Message(line: "AUTHENTICATE \(chunk)", on: session))
		session.handleCapabilityOrAuthenticationRequest(overflow)

		#expect(session.sasl.exchange == nil)
	}
}
