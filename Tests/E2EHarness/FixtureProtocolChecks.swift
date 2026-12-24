import Foundation

/// What the fixtures and the command line must accept and refuse, checked
/// without a connection.
enum FixtureProtocolChecks {
	static func run() throws {
		try optionChecks()
		try consentChecks()
		try banAccountChecks()
		try scriptedChecks()
		let sample = Diagnostics.mainThreadSummary(Data("""
		Path: /Users/private/Glasstual
		Thread_1 DispatchQueue_1: com.apple.main-thread
		+ 10 -[NSApplication run] (in AppKit) + 123 [0x123]
		+ 10 /Users/private/source.swift (in Glasstual)
		Thread_2
		+ 10 privateBackgroundSymbol (in Foundation)
		""".utf8))
		guard sample.contains("AppKit: [NSApplication run]"), !sample.contains("private"),
		      !sample.contains("0x123")
		else {
			throw HarnessFailure.assertion("Sample privacy filter failed")
		}
		var registered = FixtureProtocol(reject: false, messaging: false)
		for line in FixtureProtocol.registration.compactMap(\.first) {
			_ = try registered.receive(line)
		}
		guard registered.registrationIndex == FixtureProtocol.registration.count
		else { throw HarnessFailure.assertion("Registration self-test failed") }
		for line in ["PASS private", "AUTHENTICATE private", "USER wrong 0 * :private", "QUIT E2E_QUIT",
		             "JOIN #wrong"]
		{
			var state = registered
			try mustReject { _ = try state.receive(line) }
		}
		var outOfOrder = FixtureProtocol(reject: false, messaging: false)
		try mustReject { _ = try outOfOrder.receive("NICK e2euser") }
		try mustReject { try registered.eof(pending: Data()) }
		_ = try registered.receive("PONG E2E_PING")
		try mustReject { _ = try registered.receive("PONG E2E_PING") }
		_ = try registered.receive("QUIT E2E_QUIT")
		try registered.eof(pending: Data())
		try mustReject { try registered.eof(pending: Data([1])) }
		try mustReject { _ = try registered.receive("MODE e2euser") }
		var channel = FixtureProtocol(reject: false, messaging: true)
		for line in FixtureProtocol.registration.compactMap(\.first) {
			_ = try channel.receive(line)
		}
		_ = try channel.receive("PONG E2E_PING")
		try mustReject { _ = try channel.receive("PRIVMSG #e2e :E2E_TYPED_MESSAGE") }
		_ = try channel.receive("JOIN #e2e")
		try mustReject { _ = try channel.receive("PRIVMSG #e2e :fixture: E2E_TYPED_REPLY") }
		_ = try channel.receive("PRIVMSG #e2e :E2E_TYPED_MESSAGE")
		try mustReject { _ = try channel.receive("QUIT E2E_QUIT") }
		_ = try channel.receive("PRIVMSG #e2e :fixture: E2E_TYPED_REPLY")
		_ = try channel.receive("QUIT E2E_QUIT")
		try channel.eof(pending: Data())
		try deniedJoinChecks()
		try snapshotChecks()
		try interactionValidatorChecks()
		var acknowledgements = FixtureACKParser()
		try acknowledgements.receive(Data([0, 0]), sent: 10)
		try acknowledgements.receive(Data([0, 5, 0, 0, 0, 10]), sent: 10)
		guard acknowledgements.acknowledged == 10,
		      acknowledgements.pending.isEmpty
		else { throw HarnessFailure.assertion("Fragmented DCC ACK parser failed") }
		try mustReject { try acknowledgements.receive(Data([0, 0, 0, 9]), sent: 10) }
		var overshoot = FixtureACKParser()
		try mustReject { try overshoot.receive(Data([0, 0, 0, 11]), sent: 10) }
	}

	/// `--only` selects exactly the names it is given, and refuses a list that
	/// is empty or names something unknown.
	private static func optionChecks() throws {
		let known = FixtureMode.allCases.map(\.rawValue)
		func selection(_ list: String) throws -> Set<String>? {
			try Options(["fixtures", "--only", list]).selection(from: known, kind: "fixture")
		}
		for list in ["", ",", "typo", "registration,typo"] {
			do {
				_ = try selection(list)
			} catch HarnessFailure.setup {
				continue
			}
			throw HarnessFailure.assertion("--only accepted a list it cannot run")
		}
		guard try selection("registration") == ["registration"],
		      try Options(["fixtures"]).selection(from: known, kind: "fixture") == nil
		else { throw HarnessFailure.assertion("--only did not select what it names") }
	}

	private static func consentChecks() throws {
		let pass = "PASS " + SASLConsentFixture.serverSecret
		let payload = "AUTHENTICATE " + SASLConsentFixture.expectedPayload
		let identity = ["NICK e2euser", "USER e2euser 0 * :Synthetic E2E User"]
		func feed(_ answer: SASLConsentFixture.Answer, _ lines: [String]) throws -> SASLConsentFixture {
			var fixture = SASLConsentFixture(answer: answer)
			for line in lines {
				_ = try fixture.register(line)
			}
			return fixture
		}

		// Don't Send: registration without PASS or SASL.
		let declined = try feed(.decline, ["CAP LS 302"] + identity + ["CAP END"])
		guard declined.finished, declined.evidence == declined.expectedEvidence
		else { throw HarnessFailure.assertion("Declined consent self-test failed") }
		var passAfterDecline = try feed(.decline, ["CAP LS 302"])
		try mustReject { _ = try passAfterDecline.register(pass) }
		var saslAfterDecline = try feed(.decline, ["CAP LS 302"] + identity)
		try mustReject { _ = try saslAfterDecline.register("CAP REQ :sasl") }
		var nothingBeforeCapabilities = SASLConsentFixture(answer: .decline)
		try mustReject { _ = try nothingBeforeCapabilities.register("NICK e2euser") }

		// Send Password: PASS before NICK, then SASL PLAIN with the account secret.
		let sasl = ["CAP LS 302", pass] + identity + ["CAP REQ :sasl", "AUTHENTICATE PLAIN"]
		var sent = try feed(.send, sasl)
		try mustReject { _ = try sent.register("AUTHENTICATE aGVsbG8=") }
		var sentAgain = try feed(.send, sasl)
		_ = try sentAgain.register(payload)
		try mustReject { _ = try sentAgain.register(payload) }
		var nickBeforePass = try feed(.send, ["CAP LS 302"])
		try mustReject { _ = try nickBeforePass.register("NICK e2euser") }
		var passBeforeCapabilities = SASLConsentFixture(answer: .send)
		try mustReject { _ = try passBeforeCapabilities.register(pass) }
		var secretOnAnotherCommand = try feed(.send, sasl)
		try mustReject { _ = try secretOnAnotherCommand.register("PRIVMSG x :" + SASLConsentFixture.secret) }
		var serverSecretElsewhere = try feed(.send, ["CAP LS 302"])
		try mustReject { _ = try serverSecretElsewhere.register("PRIVMSG x :" + SASLConsentFixture.serverSecret) }
		var endedTooSoon = try feed(.send, sasl)
		try mustReject { _ = try endedTooSoon.register("CAP END") }
		var complete = try feed(.send, sasl + [payload, "CAP END"])
		guard complete.finished, complete.evidence == complete.expectedEvidence
		else { throw HarnessFailure.assertion("Sent consent self-test failed") }
		for secret in [SASLConsentFixture.secret, SASLConsentFixture.expectedPayload, SASLConsentFixture.serverSecret] {
			try mustReject { _ = try complete.receive(ClientLine("PRIVMSG x :" + secret), pongSeen: true) }
		}
		try mustReject { _ = try complete.receive(ClientLine(pass), pongSeen: true) }
	}

	private static func banAccountChecks() throws {
		var fixture = BanAccountFixture()
		for line in ["CAP LS 302", "NICK e2euser", "USER e2euser 0 * :Synthetic E2E User", "CAP REQ :account-notify"] {
			_ = try fixture.register(line)
		}
		let welcome = try fixture.register("CAP END")
		guard fixture.registration.isRegistered, welcome.contains(where: { $0.contains("ACCOUNTEXTBAN=account") })
		else { throw HarnessFailure.assertion("Ban Account registration self-test failed") }
		try mustReject { _ = try fixture.receive(ClientLine("JOIN #e2e"), pongSeen: false) }
		_ = try fixture.receive(ClientLine("JOIN #e2e"), pongSeen: true)
		var wrongBan = fixture
		try mustReject { _ = try wrongBan.receive(ClientLine("MODE #e2e +b fixture!*@*"), pongSeen: true) }
		var otherAccount = fixture
		try mustReject { _ = try otherAccount.receive(ClientLine("MODE #e2e +b ~account:noaccount"), pongSeen: true) }
		_ = try fixture.receive(ClientLine(BanAccountFixture.expectedBan), pongSeen: true)
		guard fixture.finished else { throw HarnessFailure.assertion("Ban Account self-test failed") }
		try mustReject { _ = try fixture.receive(ClientLine(BanAccountFixture.expectedBan), pongSeen: true) }
	}

	private static func deniedJoinChecks() throws {
		var state = FixtureProtocol(reject: false, messaging: false, deniedJoin: DeniedJoinFixture())
		for line in FixtureProtocol.registration.compactMap(\.first) {
			_ = try state.receive(line)
		}
		_ = try state.receive("PONG E2E_PING")
		try mustReject { _ = try state.receive("JOIN #retry") }
		_ = try state.receive("JOIN #other")
		let denial = try state.receive("JOIN #retry")
		guard denial.first?.contains("477 e2euser #retry") == true
		else { throw HarnessFailure.assertion("Expected 477") }
		try mustReject { _ = try state.receive("JOIN #retry") }
		try mustReject { _ = try state.receive("PRIVMSG NickServ :IDENTIFY private") }
		_ = try state.receive("PRIVMSG NickServ :IDENTIFY E2E_SYNTHETIC")
		try mustReject { _ = try state.receive("JOIN #other") }
		try mustReject { _ = try state.receive("QUIT E2E_QUIT") }
		_ = try state.receive("JOIN #retry")
		try mustReject { _ = try state.receive("JOIN #retry") }
		_ = try state.receive("QUIT E2E_QUIT")
		try state.eof(pending: Data())
	}

	private static func interactionValidatorChecks() throws {
		var burst = InteractiveFixture(mode: .burstResponsiveness)
		try mustReject { _ = try burst.receive("PRIVMSG fixture :E2E_BURST_SWITCH_1", joined: true) }
		_ = try burst.receive("PRIVMSG fixture :E2E_BURST_START", joined: true)
		try mustReject { _ = try burst.receive("PRIVMSG fixture :E2E_BURST_SWITCH_2", joined: true) }
		// A chat offer is answered as a chat: the token it named, and no file.
		for answer in ["DCC SCHAT chat 2130706433 5000 424242", "DCC SSEND e2e-transfer.bin 2130706433 5000 100003 424241",
		               "DCC CHAT chat 2130706433 5000 424241", "DCC SCHAT chat 2130706433 0 424241"]
		{
			var chat = InteractiveFixture(mode: .dccSecureChat, usesPassiveDCC: true)
			_ = try chat.receive("PRIVMSG fixture :E2E_DCC_OFFER", joined: false)
			try mustReject { _ = try chat.receive("PRIVMSG fixture :\u{01}\(answer)\u{01}", joined: false) }
		}
	}

	private static func snapshotChecks() throws {
		var snapshot: [String: Any] = ["format": "GlasstualConfiguration", "version": 1,
		                               "preferences": ["Connection -> Confirm Quit": true], "unset": [String](),
		                               "clients": [["connectionName": "E2E", "nickname": "e2euser",
		                                            "serverList": [["serverAddress": "127.0.0.1"]]]]]
		func encoded() throws -> Data {
			try PropertyListSerialization.data(
				fromPropertyList: snapshot,
				format: .xml,
				options: 0
			)
		}
		try ConfigurationSnapshotFixture.validate(encoded())
		snapshot["version"] = 2
		try mustReject { try ConfigurationSnapshotFixture.validate(encoded()) }
		snapshot["version"] = 1
		snapshot["preferences"] = ["Connection -> Confirm Quit": false]
		try mustReject { try ConfigurationSnapshotFixture.validate(encoded()) }
		snapshot["preferences"] = ["Connection -> Confirm Quit": true]
		snapshot["clients"] = [["connectionName": "private", "nickname": "private"]]
		try mustReject { try ConfigurationSnapshotFixture.validate(encoded()) }
	}

	/// What the other scripted fixtures must refuse.
	private static func scriptedChecks() throws {
		func registered<Fixture: ScriptedFixture>(_ fixture: Fixture, requesting requests: [String]) throws -> Fixture {
			var fixture = fixture
			for line in ["CAP LS 302", "NICK e2euser", "USER e2euser 0 * :Synthetic E2E User"] + requests.map({ "CAP REQ :" + $0 }) {
				_ = try fixture.register(line)
			}
			return fixture
		}

		var unoffered = AccountRegistrationFixture()
		_ = try unoffered.register("CAP LS 302")
		try mustReject { _ = try unoffered.register("CAP REQ :sasl") }
		var unrequested = try registered(AccountRegistrationFixture(), requesting: [])
		try mustReject { _ = try unrequested.register("CAP END") }
		var account = try registered(AccountRegistrationFixture(), requesting: ["draft/account-registration"])
		_ = try account.register("CAP END")
		try mustReject { _ = try account.receive(ClientLine("VERIFY e2eaccount E2E-CODE-4242"), pongSeen: true) }
		try mustReject { _ = try account.receive(ClientLine("REGISTER * * private"), pongSeen: true) }
		try mustReject {
			_ = try account.receive(ClientLine("PRIVMSG x :" + AccountRegistrationFixture.password), pongSeen: true)
		}

		var sasl = try registered(SASLSignInFixture(), requesting: ["sasl"])
		var scram = sasl
		try mustReject { _ = try scram.register("AUTHENTICATE SCRAM-SHA-256") }
		_ = try sasl.register("AUTHENTICATE PLAIN")
		try mustReject { _ = try sasl.register("AUTHENTICATE cHJpdmF0ZQ==") }

		var reply = try registered(PrivateReplyFixture(), requesting: ["message-tags"])
		_ = try reply.register("CAP END")
		_ = try reply.receive(ClientLine("JOIN #e2e"), pongSeen: true)
		try mustReject { _ = try reply.receive(ClientLine("PRIVMSG fixture :E2E_PRIVATE_REPLY"), pongSeen: true) }
		let typing = ClientLine("@+typing=active TAGMSG #e2e")
		guard typing.isTypingNotification, ClientLine("@+draft/react=x TAGMSG #e2e").isTypingNotification == false else {
			throw HarnessFailure.assertion("Typing notification self-test failed")
		}

		var history = try registered(HistoryFixture(.gap), requesting: ["batch server-time message-tags", "draft/chathistory"])
		_ = try history.register("CAP END")
		try mustReject { _ = try history.receive(ClientLine("CHATHISTORY LATEST #e2e * 2"), pongSeen: true) }
		_ = try history.receive(ClientLine("JOIN #e2e"), pongSeen: true)
		try mustReject { _ = try history.receive(ClientLine("CHATHISTORY AFTER #e2e msgid=private 2"), pongSeen: true) }
		try mustReject { _ = try history.receive(ClientLine("CHATHISTORY AROUND #e2e msgid=e2e-1 2"), pongSeen: true) }
	}

	private static func mustReject(_ operation: () throws -> Void) throws {
		do {
			try operation()
		} catch let HarnessFailure.assertion(message) {
			guard !message.contains("private")
			else { throw HarnessFailure.assertion("Fixture diagnostic leaked input") }
			return
		}
		throw HarnessFailure.assertion("Invalid fixture input was accepted")
	}
}
