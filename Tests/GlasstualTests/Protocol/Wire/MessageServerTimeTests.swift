// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/// How a bouncer's or server's timestamp becomes a date, and when that date
/// makes a line replay.
struct MessageServerTimeTests {
	/// A `@time` tag is server-controlled text; only what can be a Unix time in
	/// seconds is read.
	nonisolated static let rejectedStamps = [
		"", ".", "abc", "nan", "inf", "-inf", "1e400", "100000000000.1", String(repeating: "9", count: 40),
	]

	@Test("A stamp that is not a usable time reads as no time", arguments: Self.rejectedStamps)
	func unusableStampIsNil(_ value: String) {
		#expect(ircWireTimestampDate(from: value) == nil)
	}

	@Test(
		"Whole and fractional Unix seconds are read",
		arguments: [("1700000000", 1_700_000_000.0), ("1700000000.5", 1_700_000_000.5), ("0", 0.0)]
	)
	func plausibleStampIsRead(_ value: String, _ seconds: TimeInterval) {
		#expect(ircWireTimestampDate(from: value)?.timeIntervalSince1970 == seconds)
	}

	@Test("The bound is inclusive at 1e11 and exclusive past it")
	func boundIsInclusive() {
		#expect(ircWireTimestampDate(from: "100000000000") != nil)
		#expect(ircWireTimestampDate(from: "100000000001") == nil)
		#expect(ircWireTimestampDate(from: "-100000000000") != nil)
		#expect(ircWireTimestampDate(from: "-100000000001") == nil)
	}

	struct ReplayCase: Sendable {
		let age: TimeInterval
		let batch: Bool
		let bouncer: Bool
		let replayed: Bool
	}

	nonisolated static let replayCases: [ReplayCase] = [
		ReplayCase(age: 0, batch: true, bouncer: false, replayed: true),
		ReplayCase(age: 0, batch: true, bouncer: true, replayed: true),
		ReplayCase(age: 500, batch: false, bouncer: false, replayed: false),
		ReplayCase(age: 31, batch: false, bouncer: true, replayed: true),
		ReplayCase(age: 30, batch: false, bouncer: true, replayed: false),
		ReplayCase(age: 5, batch: false, bouncer: true, replayed: false),
		ReplayCase(age: -500, batch: false, bouncer: true, replayed: false),
	]

	@Test("Replay is a batch, or a stale stamp from a known bouncer", arguments: Self.replayCases)
	func replayDecision(_ testCase: ReplayCase) {
		let arrived = Date(timeIntervalSince1970: 1_700_000_000)

		#expect(
			messageIsReplayed(
				serverTime: arrived.addingTimeInterval(-testCase.age),
				arrivedAt: arrived,
				inReplayBatch: testCase.batch,
				isKnownBouncer: testCase.bouncer
			) == testCase.replayed
		)
	}

	private static let context = MessageParsingContext(serverTimeEnabled: true)

	@Test("A garbage stamp leaves the arrival time alone", arguments: ["@time=yesterday", "@time=", "@t=1e400"])
	func garbageStampIsIgnored(_ tag: String) throws {
		let message = try #require(Message(line: "\(tag) :n!u@h PRIVMSG #c :hi", context: Self.context))

		#expect(message.hasServerTime == false)
		#expect(message.isReplayed == false)
	}

	@Test("An old stamp is replay only from a known bouncer")
	func staleStampNeedsABouncer() throws {
		let line = "@time=2001-01-01T00:00:00Z :n!u@h PRIVMSG #c :hi"
		let ordinary = try #require(Message(line: line, context: Self.context))
		var bouncerContext = Self.context
		bouncerContext.isKnownBouncer = true
		let bounced = try #require(Message(line: line, context: bouncerContext))

		#expect(ordinary.isReplayed == false)
		#expect(bounced.isReplayed)
	}
}
