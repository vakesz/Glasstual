// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/** The raw traffic window is a transcript of everything the session writes, and
 people paste it into bug reports. Everything the session writes includes the
 server password, the SASL exchange, the oper password and a NickServ
 IDENTIFY — so what the window shows has to say which command went out without
 saying what the credential was. */
@MainActor
@Suite("Raw traffic redaction")
struct WireRedactionTests {
	private let mask = "••••••"

	@Test("A server password is masked and the command stays legible")
	func serverPasswordIsMasked() {
		#expect(WireRedaction.redactedRawChatLine("PASS :hunter2") == "PASS \(mask)")
		#expect(WireRedaction.redactedRawChatLine("PASS hunter2") == "PASS \(mask)")
	}

	/// A bouncer password is several parameters wide (`PASS user/network:pass`
	/// is one form, `PASS pass 0210 ident` another), so none of them survive.
	@Test("Every parameter of a multi-parameter PASS is masked")
	func multiParameterPasswordsAreFullyMasked() {
		let redacted = WireRedaction.redactedRawChatLine("PASS hunter2 0210 ident")

		#expect(redacted == "PASS \(mask)")
		#expect(redacted.contains("hunter2") == false)
		#expect(redacted.contains("ident") == false)
	}

	@Test("A SASL payload is masked, and its two control answers are not")
	func saslPayloadsAreMasked() {
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE bWFyYQBtYXJhAHM=") == "AUTHENTICATE \(mask)")
		// "+" is the empty response and "*" aborts: neither carries a secret.
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE +") == "AUTHENTICATE +")
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE *") == "AUTHENTICATE *")
		/* The mechanism name is what makes the exchange readable at all: masked,
		 the log could not say which mechanism a login failed under. Only the
		 names this session is able to send are spared; anything else is a
		 payload. */
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE PLAIN") == "AUTHENTICATE PLAIN")
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE EXTERNAL") == "AUTHENTICATE EXTERNAL")
		#expect(
			WireRedaction.redactedRawChatLine("AUTHENTICATE SCRAM-SHA-256")
				== "AUTHENTICATE SCRAM-SHA-256"
		)
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE ANONYMOUS") == "AUTHENTICATE \(mask)")
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE OAUTHBEARER") == "AUTHENTICATE OAUTHBEARER")
		#expect(WireRedaction.redactedRawChatLine("AUTHENTICATE SCRAM-SHA-512") == "AUTHENTICATE SCRAM-SHA-512")
		#expect(
			WireRedaction
				.redactedRawChatLine("AUTHENTICATE biwsAWhvc3Q9aXJjLmV4YW1wbGUubmV0AXBvcnQ9NjY5NwFhdXRoPUJlYXJlciB2RjlkZnQ0cW1UAQE=")
				== "AUTHENTICATE \(mask)"
		)
	}

	/// The oper name is not the secret, and losing it would leave the line
	/// saying nothing about which account was used.
	@Test("OPER keeps its account name and loses its password")
	func operPasswordIsMasked() {
		#expect(WireRedaction.redactedRawChatLine("OPER mara hunter2") == "OPER mara \(mask)")
	}

	@Test("A NickServ IDENTIFY is masked whichever command carried it")
	func nickServIdentificationIsMasked() {
		#expect(
			WireRedaction.redactedRawChatLine("PRIVMSG NickServ :IDENTIFY hunter2")
				== "PRIVMSG NickServ :IDENTIFY \(mask)"
		)
		#expect(
			WireRedaction.redactedRawChatLine("NICKSERV IDENTIFY hunter2")
				== "NICKSERV IDENTIFY \(mask)"
		)
		#expect(WireRedaction.redactedRawChatLine("NS IDENTIFY mara hunter2").contains("hunter2") == false)
	}

	/** The redacted line is a log of what went out, so it has to keep the shape
	 that went out. Rebuilding the parameters flat dropped the trailing `:`, and
	 a line that no longer parses the way the wire did is one nobody reading a
	 bug report can match against the server's side of it. */
	@Test("A trailing parameter stays a trailing parameter")
	func trailingParametersKeepTheirColon() {
		#expect(
			WireRedaction.redactedRawChatLine("NICKSERV :IDENTIFY hunter2")
				== "NICKSERV :IDENTIFY \(mask)"
		)
		#expect(
			WireRedaction.redactedRawChatLine("NICKSERV IDENTIFY :hunter2 extra")
				== "NICKSERV IDENTIFY :\(mask) \(mask)"
		)
		#expect(
			WireRedaction.redactedRawChatLine("NS SET PASSWORD :hunter2")
				== "NS SET PASSWORD :\(mask)"
		)
	}

	/// Message tags and a source prefix name nothing secret, and dropping them
	/// would make the logged line stop matching what went out.
	@Test("Tags and a source prefix are kept whole")
	func tagsAndPrefixSurvive() {
		#expect(
			WireRedaction.redactedRawChatLine("@label=42 PRIVMSG NickServ :IDENTIFY hunter2")
				== "@label=42 PRIVMSG NickServ :IDENTIFY \(mask)"
		)
	}

	/// Redaction that rewrote ordinary traffic would make the window useless
	/// for the thing it exists for.
	@Test(arguments: [
		"PRIVMSG #glasstual :hello there",
		"JOIN #glasstual",
		"CAP REQ :sasl multi-prefix",
		"PING irc.example.net",
		"",
	])
	func ordinaryTrafficIsUntouched(_ line: String) {
		#expect(WireRedaction.redactedRawChatLine(line) == line)
	}

	@Test("Channel keys in JOIN are masked and the channels stay legible")
	func joinKeysAreMasked() {
		#expect(WireRedaction.redactedRawChatLine("JOIN #a swordfish") == "JOIN #a \(mask)")
		#expect(
			WireRedaction.redactedRawChatLine("JOIN #a,#b,#c k1,,k3")
				== "JOIN #a,#b,#c \(mask),,\(mask)"
		)
		#expect(WireRedaction.redactedRawChatLine("JOIN #a,#b") == "JOIN #a,#b")
		#expect(WireRedaction.redactedRawChatLine("JOIN #a :swordfish") == "JOIN #a :\(mask)")
	}

	@Test("A channel key set or removed with MODE is masked")
	func modeKeysAreMasked() {
		#expect(WireRedaction.redactedRawChatLine("MODE #a +k swordfish") == "MODE #a +k \(mask)")
		#expect(WireRedaction.redactedRawChatLine("MODE #a -k swordfish") == "MODE #a -k \(mask)")
		#expect(WireRedaction.redactedRawChatLine("MODE #a +lk 10 swordfish") == "MODE #a +lk 10 \(mask)")
		#expect(WireRedaction.redactedRawChatLine("MODE #a +kl swordfish 10") == "MODE #a +kl \(mask) 10")
		#expect(WireRedaction.redactedRawChatLine("MODE #a +o-k mara swordfish") == "MODE #a +o-k mara \(mask)")
		// `-l` takes no argument, so the key is the first one.
		#expect(WireRedaction.redactedRawChatLine("MODE #a -lk swordfish") == "MODE #a -lk \(mask)")
		#expect(WireRedaction.redactedRawChatLine("MODE #a +k :swordfish") == "MODE #a +k :\(mask)")
	}

	@Test("A mode string with a letter this walk does not know masks every argument")
	func unknownModeLettersFailClosed() {
		#expect(WireRedaction.redactedRawChatLine("MODE #a +Xk 5 swordfish") == "MODE #a +Xk \(mask) \(mask)")
	}

	@Test("Modes that carry no key are untouched")
	func keylessModesAreUntouched() {
		#expect(WireRedaction.redactedRawChatLine("MODE #a +b bad!*@*") == "MODE #a +b bad!*@*")
		#expect(WireRedaction.redactedRawChatLine("MODE #a") == "MODE #a")
		#expect(WireRedaction.redactedRawChatLine("MODE mara +i") == "MODE mara +i")
	}

	/// Each row is a way a password reaches the wire.
	@Test("Every credential form is masked and the rest of the line kept", arguments: [
		("BOUNCER ADDNETWORK name=x;pass=hunter2", "BOUNCER ADDNETWORK name=x;pass=••••••"),
		("BOUNCER ADDNETWORK name=x;PASS=hunter2;host=h", "BOUNCER ADDNETWORK name=x;PASS=••••••;host=h"),
		("BOUNCER CHANGENETWORK 1 host=h;pass=hunter2", "BOUNCER CHANGENETWORK 1 host=h;pass=••••••"),
		(
			"PRIVMSG BouncerServ :network create -addr x -pass hunter2",
			"PRIVMSG BouncerServ :network create -addr x -pass ••••••"
		),
		("PRIVMSG BouncerServ :network create -password hunter2", "PRIVMSG BouncerServ :network create -password ••••••"),
		("PRIVMSG BouncerServ :network create --pass hunter2", "PRIVMSG BouncerServ :network create --pass ••••••"),
		("PRIVMSG BouncerServ :network create -pass=hunter2", "PRIVMSG BouncerServ :network create -pass=••••••"),
		(
			"PRIVMSG BouncerServ :network create -pass \"a hunter2\"",
			"PRIVMSG BouncerServ :network create -pass •••••• ••••••"
		),
		("PRIVMSG BouncerServ :sasl set-plain user hunter2", "PRIVMSG BouncerServ :sasl set-plain •••••• ••••••"),
		("BOUNCERSERV network create -pass hunter2", "BOUNCERSERV network create -pass ••••••"),
		("IDENTIFY hunter2", "IDENTIFY ••••••"),
		("IDENTIFY nick hunter2", "IDENTIFY •••••• ••••••"),
		("CHANSERV REGISTER #c hunter2", "CHANSERV REGISTER •••••• ••••••"),
		("CS IDENTIFY #c hunter2", "CS IDENTIFY •••••• ••••••"),
		("NOTICE NickServ :IDENTIFY hunter2", "NOTICE NickServ :IDENTIFY ••••••"),
		("CPRIVMSG NickServ #swift :IDENTIFY hunter2", "CPRIVMSG NickServ #swift :IDENTIFY ••••••"),
		("CNOTICE NickServ #swift :IDENTIFY hunter2", "CNOTICE NickServ #swift :IDENTIFY ••••••"),
		("PRIVMSG N :AUTH mara hunter2", "PRIVMSG N :AUTH •••••• ••••••"),
		("PRIVMSG N@services.example.net :LOGIN mara hunter2", "PRIVMSG N@services.example.net :LOGIN •••••• ••••••"),
		("PRIVMSG Themis :REGISTER hunter2 a@example.org", "PRIVMSG Themis :REGISTER •••••• ••••••"),
		("PRIVMSG C :IDENTIFY hunter2", "PRIVMSG C :IDENTIFY ••••••"),
		("MODE #c -o nick +k hunter2", "MODE #c -o nick +k ••••••"),
		("MODE #c +lk 10 hunter2", "MODE #c +lk 10 ••••••"),
		("MODE #c -k hunter2", "MODE #c -k ••••••"),
		("MODE #c +X 5 +k hunter2", "MODE #c +X •••••• •••••• ••••••"),
		(":srv 324 me #c +kl hunter2 10", ":srv 324 me #c +kl •••••• 10"),
		("PASS \u{301}hunter2", "PASS ••••••"),
		// A target list with a service in it, wherever it stands.
		("PRIVMSG NickServ,mara :IDENTIFY hunter2", "PRIVMSG NickServ,mara :IDENTIFY ••••••"),
		("PRIVMSG mara,NickServ :IDENTIFY hunter2", "PRIVMSG mara,NickServ :IDENTIFY ••••••"),
		("NOTICE #c,Q@CServe.quakenet.org :AUTH mara hunter2", "NOTICE #c,Q@CServe.quakenet.org :AUTH •••••• ••••••"),
		(
			"PRIVMSG mara,BouncerServ :network create -pass hunter2",
			"PRIVMSG mara,BouncerServ :network create -pass ••••••"
		),
		// A mode string and its arguments in one trailing parameter.
		("MODE #c :+k hunter2", "MODE #c :+k ••••••"),
		("MODE #c :-k hunter2", "MODE #c :-k ••••••"),
		("MODE #c :+k  hunter2", "MODE #c :+k  ••••••"),
		("MODE #c :+kl hunter2 10", "MODE #c :+kl •••••• 10"),
		("MODE #c :+lk 10 hunter2", "MODE #c :+lk 10 ••••••"),
		("MODE #c :-o nick +k hunter2", "MODE #c :-o nick +k ••••••"),
		("MODE #c +o nick :+k hunter2", "MODE #c +o nick :+k ••••••"),
		("MODE #c :+k my hunter2", "MODE #c :+k •••••• ••••••"),
		("MODE #c :+X 5 +k hunter2", "MODE #c :+X •••••• •••••• ••••••"),
		(":srv 324 me #c :+k hunter2", ":srv 324 me #c :+k ••••••"),
		(":srv 324 me #c :+ntkl hunter2 10", ":srv 324 me #c :+ntkl •••••• 10"),
		// One trailing parameter that is owed to a letter is one argument.
		("MODE #c +kl hunter2 10", "MODE #c +kl •••••• 10"),
		("MODE #c +kl :my hunter2 10", "MODE #c +kl :••••••"),
	])
	func credentialsAreMasked(_ line: String, _ expected: String) {
		let redacted = WireRedaction.redactedRawChatLine(line)

		#expect(redacted == expected)
		#expect(redacted.contains("hunter2") == false)
	}

	/// GeekNode's C groups its commands by what they act on, so the verb is the
	/// second word there.
	@Test("A verb in second place is masked for every service", arguments: [
		"C", "C@services.example.net", "L", "N", "Q", "Themis", "X", "NickServ", "ChanServ", "AuthServ",
	])
	func secondWordVerbsAreMasked(_ service: String) {
		#expect(
			WireRedaction.redactedRawChatLine("PRIVMSG \(service) :NICK REGISTER hunter2 mara@example.org")
				== "PRIVMSG \(service) :NICK REGISTER \(mask) \(mask)"
		)
		#expect(
			WireRedaction.redactedRawChatLine("PRIVMSG \(service) :nick identify hunter2")
				== "PRIVMSG \(service) :nick identify \(mask)"
		)
		#expect(
			WireRedaction.redactedRawChatLine("PRIVMSG \(service) :NICK SET PASSWORD hunter2")
				== "PRIVMSG \(service) :NICK SET PASSWORD \(mask)"
		)
	}

	@Test("A verb in second place is masked in a service's own command", arguments: ["NS", "CS", "NICKSERV"])
	func secondWordVerbsAreMaskedInServiceCommands(_ command: String) {
		#expect(
			WireRedaction.redactedRawChatLine("\(command) NICK REGISTER hunter2 mara@example.org")
				== "\(command) NICK REGISTER \(mask) \(mask)"
		)
	}

	@Test("Lines that only resemble a credential come back unchanged", arguments: [
		"PRIVMSG bob :please register hunter2",
		"PRIVMSG #c :please register hunter2",
		"PRIVMSG bob,#c :nick register hunter2",
		"PRIVMSG C :NICK INFO mara",
		"PRIVMSG C :NICK SET EMAIL mara@example.org",
		"PRIVMSG NickServ :HELP REGISTER",
		"MODE #c :+o nick",
		"MODE #c :+b bad!*@*",
		"MODE #c +o nick",
		"MODE #c +X nick",
		"BOUNCER LISTNETWORKS",
		"BOUNCER ADDNETWORK name=x;host=h",
		"PRIVMSG BouncerServ :network status",
		"PRIVMSG #c :my -pass is x",
		":srv 324 me #c +nt",
	])
	func harmlessLinesAreUntouched(_ line: String) {
		#expect(WireRedaction.redactedRawChatLine(line) == line)
	}

	/// A message to somebody who merely happens to start a line with IDENTIFY
	/// is a message, not a credential.
	@Test("A conversation with a person is not treated as a service exchange")
	func messagesToPeopleAreNotRedacted() {
		let line = "PRIVMSG mara :IDENTIFY yourself"

		#expect(WireRedaction.redactedRawChatLine(line) == line)
	}

	/// The window prints what this returns, so the whole path is what matters:
	/// a session with the traffic window open must not log the password.
	@Test("The traffic window prints the redacted line")
	func theWindowPrintsTheRedactedLine() {
		let session = TestServerSession(configDictionary: ["nickname": "mara"])
		session.createRawDataLogConsole()

		session.rawDataLogOutgoingTraffic("PASS :hunter2")

		let bodies = (session.printedLines as NSArray).compactMap {
			($0 as? [String: Any])?["messageBody"] as? String
		}

		#expect(bodies.contains { $0.contains("hunter2") } == false)
		#expect(bodies.contains { $0.contains(mask) })
	}

	/// `echo-message` sends the session's own `IDENTIFY` back, so incoming
	/// traffic carries the password too.
	@Test("The traffic window masks an echoed identification")
	func theWindowMasksIncomingCredentials() {
		let session = TestServerSession(configDictionary: ["nickname": "mara"])
		session.createRawDataLogConsole()

		session.rawDataLogIncomingTraffic("@msgid=abc :mara!m@host PRIVMSG NickServ :IDENTIFY hunter2")

		let bodies = (session.printedLines as NSArray).compactMap {
			($0 as? [String: Any])?["messageBody"] as? String
		}

		#expect(bodies.contains { $0.contains("hunter2") } == false)
		#expect(bodies.contains { $0.hasPrefix(">> @msgid=abc :mara!m@host PRIVMSG NickServ :IDENTIFY") })
	}

	@Test("A credential sent to services is redacted without changing its spacing")
	func serviceCredentialsAreRedactedWithoutChangingSpacing() {
		#expect(
			WireRedaction.redactedServiceMessage("IDENTIFY hunter2", sentTo: "NickServ")
				== "IDENTIFY ••••••"
		)
		#expect(
			WireRedaction.redactedServiceMessage("SET PASSWORD old  new", sentTo: "Q@CServe.quakenet.org")
				== "SET PASSWORD ••••••  ••••••"
		)
		#expect(
			WireRedaction.redactedServiceMessage("SET EMAIL me@example.com", sentTo: "NickServ")
				== "SET EMAIL me@example.com"
		)
		#expect(
			WireRedaction.redactedServiceMessage("IDENTIFY hunter2", sentTo: "friend")
				== "IDENTIFY hunter2"
		)
	}

	@Test("REGISTER keeps its account and masks the email and password")
	func accountRegistrationIsMasked() {
		#expect(
			WireRedaction.redactedRawChatLine("REGISTER mara mara@example.org :correct horse battery")
				== "REGISTER mara \(mask) \(mask)"
		)
		#expect(WireRedaction.redactedRawChatLine("REGISTER * * hunter2") == "REGISTER * * \(mask)")
		#expect(WireRedaction.redactedRawChatLine("REGISTER mara").contains("mara"))
	}

	@Test("VERIFY keeps its account and masks the code")
	func accountVerificationIsMasked() {
		#expect(WireRedaction.redactedRawChatLine("VERIFY mara 3a8b9c") == "VERIFY mara \(mask)")
		#expect(WireRedaction.redactedRawChatLine("VERIFY * :39 41") == "VERIFY * \(mask)")
	}
}
