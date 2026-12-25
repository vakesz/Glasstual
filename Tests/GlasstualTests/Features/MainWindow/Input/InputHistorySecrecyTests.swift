// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// A line that carries a password or a code never reaches input history.
@MainActor
@Suite("Input history secrecy")
struct InputHistorySecrecyTests {
	@Test("A line that holds a secret is recognised, and one like it that holds none is not", arguments: [
		("/pass hunter2", true), ("/PASS hunter2", true), ("  /pass hunter2", true), ("hi\n/pass x", true),
		("//pass hunter2", false), ("pass hunter2", false),
		("/register * * pw", true), ("//register x y z", false),
		("/verify 1234", true), ("verify 1234", false),
		("/SASL Token abc", true), ("/sasl status", false),
		("/serverconfig server-password x", true), ("/serverconfig nickname ada", false),
		("/channelconfig key x", true), ("/channelconfig #swift key x", true), ("/channelconfig #swift topic key", false),
		("/server -TLS irc.example.test:6697 secret", true), ("/server -TLS irc.example.test:6697", false),
		("/server irc.example.test 99999 secret", true), ("/server irc.example.test 99999", false),
		("/quote PASS secret", true), ("/raw oper ada secret", true), ("/aquote AUTHENTICATE abc", true),
		("/araw REGISTER * * pw", true), ("/recv VERIFY ada 1", true),
		("/quote PRIVMSG NickServ :identify x", true), ("/quote PRIVMSG bob :identify x", false), ("/quote WHO #a", false),
		("/oper ada secret", true), ("/operator ada", false),
		("/ns identify x", true), ("/ns info ada", false), ("/ChanServ identify #a x", true), ("/nickserv help", false),
		("/msg NickServ identify x", true), ("/msg NickServ help", false), ("/msg bob identify me", false),
		("/msg bob,NickServ identify x", true), ("/query NickServ identify x", true), ("/query NickServ", false),
		("/umsg NickServ identify x", true), ("/smsg NickServ identify x", true), ("/omsg NickServ identify x", true),
		("/notice NickServ identify x", true), ("/unotice NickServ identify x", true), ("/onotice bob identify x", false),
		("/whisper NickServ identify x", true), ("/whisper bob identify x", false),
		("/timer 5 /msg NickServ identify x", true), ("/timer 5 2 msg NickServ identify x", true),
		("/timer 5 2 /msg bob identify x", false), ("/timer list", false),
		("/msg bob /sasl token abc", false), ("hello", false),
	])
	func secretLines(line: String, isSecret: Bool) {
		#expect(LocalCommand.inputCarriesSecret(line) == isSecret)
	}
}
