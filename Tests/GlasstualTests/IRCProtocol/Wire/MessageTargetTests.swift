// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Message target")
struct MessageTargetTests {
	private func target(_ wireName: String, isupport: String = "STATUSMSG=@+ PREFIX=(ov)@+ CHANTYPES=#&") -> MessageTarget {
		let session = TestServerSession()
		session.supportInfo.processConfigurationData(isupport)
		return MessageTarget(wireName, support: session.supportInfo)
	}

	@Test("A status prefix is split from the channel it narrows")
	func statusPrefixIsSplit() {
		let operators = target("@#chan")
		#expect(operators.wireName == "@#chan")
		#expect(operators.statusPrefix == "@")
		#expect(operators.name == "#chan")
		#expect(operators.isChannel)
	}

	@Test("Any other target is its own name", arguments: [
		("#chan", true), ("&local", true), ("~#party", true), ("alice", false), ("@alice", false), ("", false),
	])
	func plainTargets(_ wireName: String, _ isChannel: Bool) {
		let plain = target(wireName)
		#expect(plain.statusPrefix == nil)
		#expect(plain.name == wireName)
		#expect(plain.isChannel == isChannel)
	}

	@Test("A prefix STATUSMSG does not list is part of the name")
	func unadvertisedPrefixStays() {
		let voiced = target("+#chan", isupport: "STATUSMSG=@ PREFIX=(ov)@+ CHANTYPES=#")
		#expect(voiced.statusPrefix == nil)
		#expect(voiced.name == "+#chan")
		#expect(voiced.isChannel == false)
	}
}
