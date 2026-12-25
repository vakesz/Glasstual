// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Server session SASL negotiation")
struct ServerSessionSASLNegotiationTests {
	private func receiveAuthenticationNumeric(_ line: String, on session: TestServerSession) throws {
		let parsed = try message(line, on: session)
		let numeric = try #require(ServerNumeric(rawValue: parsed.commandNumeric))
		session.handleAuthenticationTrackingNumeric(numeric, message: parsed, shouldPrint: false)
	}

	private func expectPrintedLineContaining(_ text: String, on session: TestServerSession) {
		let bodies = (session.printedLines as NSArray).compactMap {
			($0 as? [String: Any])?["messageBody"] as? String
		}

		#expect(bodies.contains { $0.contains(text) })
	}

	private func makeSession(configuration: NSDictionary, nicknamePassword: String) -> TestServerSession {
		guard let configuration = configuration as? [String: Any] else {
			preconditionFailure("Test configuration must bridge to a Swift dictionary")
		}

		return TestServerSession(
			configDictionary: configuration,
			nicknamePassword: nicknamePassword
		)
	}

	private func message(_ line: String, on session: ServerSession) throws -> Message {
		try #require(Message(line: line, on: session))
	}

	private func capabilityCommands(of session: TestServerSession) -> [String] {
		(session.sentCapabilityCommands as NSArray).compactMap { $0 as? String }
	}

	private func sentLines(of session: TestServerSession) -> [String] {
		(session.sentLines as NSArray).compactMap { $0 as? String }
	}

	@Test("SASL is requested when the session has a password to send")
	func saslIsRequestedWhenPasswordIsConfigured() throws {
		let session = makeSession(
			configuration: ["nickname": "me", "username": "me"],
			nicknamePassword: "secret"
		)

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN,EXTERNAL",
			on: session
		))
		#expect(capabilityCommands(of: session) == ["REQ sasl"])

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP me ACK :sasl",
			on: session
		))

		#expect(session.sasl.isNegotiating)
		#expect(capabilityCommands(of: session) == ["REQ sasl"])
	}

	@Test("Negotiation ends when the server offers no mechanism the session speaks")
	func saslIsSkippedWhenOnlyUnsupportedMechanismsAreOffered() throws {
		let session = makeSession(configuration: [:], nicknamePassword: "secret")

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=SCRAM-SHA-1,GSSAPI",
			on: session
		))

		#expect(capabilityCommands(of: session) == ["END"])
	}

	@Test("SCRAM is preferred over PLAIN when both are offered")
	func scramIsPreferredOverPlain() {
		let session = makeSession(configuration: ["nickname": "me"], nicknamePassword: "secret")

		#expect(session.selectSASLMechanism(fromOffered: ["PLAIN", "SCRAM-SHA-256"]))
		#expect(session.sasl.exchange?.mechanism == .scramSHA256)
	}

	@Test("PLAIN is chosen when SCRAM is not offered")
	func plainIsChosenWhenSCRAMIsNotOffered() {
		let session = makeSession(configuration: ["nickname": "me"], nicknamePassword: "secret")

		#expect(session.selectSASLMechanism(fromOffered: ["PLAIN"]))
		#expect(session.sasl.exchange?.mechanism == .plain)
	}

	@Test("A retry moves to the next mechanism and never repeats one")
	func saslMechsRetryMovesToNextMechanism() {
		let session = makeSession(configuration: ["nickname": "me"], nicknamePassword: "secret")
		_ = session.selectSASLMechanism(fromOffered: ["PLAIN", "SCRAM-SHA-256"])

		#expect(session.sasl.exchange?.mechanism == .scramSHA256)
		#expect(session.retrySASLNegotiation())
		#expect(session.sasl.exchange?.mechanism == .plain)
		#expect(session.sasl.triedMechanisms.contains(.scramSHA256))
		#expect(session.retrySASLNegotiation() == false)
	}

	/** `AUTHENTICATE` has no reply the protocol obliges the server to send, so a
	 server that acknowledges `sasl` and then says nothing left capability
	 negotiation paused with `CAP END` unsent. Nothing noticed until the
	 four-minute retry timer took the whole connection down, which reads to the
	 user as the network being broken rather than as authentication failing. */
	@Test("Acknowledging SASL starts a deadline, and answering it stops one")
	func saslNegotiationIsBounded() throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * ACK :sasl",
			on: session
		))

		#expect(session.sasl.isNegotiating)
		#expect(session.sasl.timeoutTimer.isActive)

		session.finishSASLNegotiation(failed: false)

		#expect(session.sasl.timeoutTimer.isActive == false)
	}

	/** The deadline bounds the wait for the server's next word, not the exchange
	 as a whole. SCRAM is three challenges, each of which the session answers and
	 then waits again; armed once, the last round got whatever was left of the
	 thirty seconds the first one had already spent. */
	@Test("Every AUTHENTICATE the server sends re-arms the deadline")
	func eachSASLRoundIsBounded() throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * ACK :sasl",
			on: session
		))

		#expect(session.sasl.timeoutTimer.isActive)

		/* Stopped so that the next round having its own deadline is what the
		 assertion sees, rather than the one the request already armed. */
		session.stopSASLTimeoutTimer()

		#expect(session.sasl.timeoutTimer.isActive == false)

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net AUTHENTICATE +",
			on: session
		))

		#expect(session.sasl.isNegotiating)
		#expect(session.sasl.timeoutTimer.isActive)
	}

	/// Giving up has to leave registration able to finish: the deadline aborts
	/// the exchange and lets capability negotiation run to `CAP END`.
	@Test("The deadline aborts SASL and lets registration continue")
	func saslDeadlineAbortsAndContinues() throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * ACK :sasl",
			on: session
		))

		session.onSASLTimeoutTimer()

		#expect(session.sasl.isNegotiating == false)
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL) == false)
		#expect(session.sasl.timeoutTimer.isActive == false)
		#expect(sentLines(of: session).contains { $0.hasPrefix("AUTHENTICATE") && $0.hasSuffix("*") })
		#expect(capabilityCommands(of: session).contains("END"))
		expectPrintedLineContaining(ConnectionSafetyStrings.SASL.timedOut, on: session)
	}

	/// A server that offered no mechanism this session can speak gets no
	/// deadline either, because nothing was ever asked of it.
	@Test("No deadline runs when SASL was never requested")
	func noDeadlineWithoutSASL() throws {
		let session = makeSession(configuration: ["usesSASL": false], nicknamePassword: "secret")
		defer { session.stopAllTimers() }

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN",
			on: session
		))

		#expect(session.sasl.timeoutTimer.isActive == false)
	}

	/** PLAIN is three fields separated by U+0000. A field containing one splits
	 somewhere else on the server, which either authenticates as a name the user
	 did not type or sends the tail of the password as a separate field. */
	@Test("A credential containing a null character is refused rather than sent")
	func nullCharactersInCredentialsAbortSASL() throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "hunter\u{0}2")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * ACK :sasl",
			on: session
		))

		try session.handleCapabilityOrAuthenticationRequest(message("AUTHENTICATE +", on: session))

		let lines = sentLines(of: session)

		#expect(lines.contains { $0.contains("hunter") } == false)
		#expect(lines.contains { $0.hasPrefix("AUTHENTICATE") && $0.hasSuffix("*") })
		#expect(session.sasl.isNegotiating == false)
		expectPrintedLineContaining(
			ConnectionSafetyStrings.SASL.credentialsContainNullCharacter, on: session
		)
	}

	/** Asking whether SASL can be requested is a question. It is asked again on
	 every `CAP NEW` and `CAP DEL`, so choosing the mechanism inside it let a
	 late advertisement replace the mechanism of an exchange already in flight —
	 and the reply the session then sent belonged to neither. */
	@Test("A late SASL advertisement does not replace an in-flight mechanism")
	func aLateAdvertisementDoesNotReplaceTheMechanism() throws {
		let session = makeSession(
			configuration: ["usesSASL": true, "saslMechanismPreference": "SCRAM-SHA-256"],
			nicknamePassword: "secret"
		)
		defer { session.stopAllTimers() }
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=SCRAM-SHA-256,PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * ACK :sasl",
			on: session
		))

		let chosen = session.sasl.exchange?.mechanism

		#expect(chosen == .scramSHA256)

		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * NEW :sasl=PLAIN",
			on: session
		))

		#expect(session.sasl.exchange?.mechanism == chosen)
	}

	/** A 904 refuses one attempt, not the login. A certificate the account does
	 not know fails EXTERNAL while the password would still pass, so the session
	 moves on to the next mechanism both sides speak and only gives up when none
	 is left. */
	@Test("A refused mechanism falls back to the next one before negotiation ends")
	func refusedMechanismFallsBack() throws {
		let session = makeSession(
			configuration: ["usesSASL": true, "saslMechanismPreference": "PLAIN"],
			nicknamePassword: "secret"
		)
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=PLAIN,SCRAM-SHA-256",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * ACK :sasl", on: session))
		try #require(session.sasl.exchange?.mechanism == .plain)

		try receiveAuthenticationNumeric(":irc.example.net 904 me :SASL authentication failed", on: session)

		#expect(session.sasl.exchange?.mechanism == .scramSHA256)
		#expect(sentLines(of: session).last == "AUTHENTICATE SCRAM-SHA-256")
		#expect(session.sasl.isNegotiating)
		#expect(capabilityCommands(of: session).contains("END") == false)

		try receiveAuthenticationNumeric(":irc.example.net 904 me :SASL authentication failed", on: session)

		#expect(session.sasl.isNegotiating == false)
		#expect(capabilityCommands(of: session).last == "END")
	}

	@Test("SCRAM-SHA-512 is tried first and a refusal falls back to SCRAM-SHA-256")
	func scramSHA512FallsBackToSHA256() throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=SCRAM-SHA-512,SCRAM-SHA-256,PLAIN",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * ACK :sasl", on: session))

		#expect(sentLines(of: session).last == "AUTHENTICATE SCRAM-SHA-512")

		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net AUTHENTICATE +", on: session))
		#expect(session.sasl.exchange?.scramClient?.hash == .sha512)

		try receiveAuthenticationNumeric(":irc.example.net 904 me :SASL authentication failed", on: session)

		#expect(session.sasl.exchange?.mechanism == .scramSHA256)
		#expect(sentLines(of: session).last == "AUTHENTICATE SCRAM-SHA-256")
	}

	/** Once SASL has finished, a 900 answers something else — a NickServ
	 `IDENTIFY` after the login failed — and the SCRAM check that guards the
	 exchange must not turn it away on the strength of a leftover mechanism. */
	@Test("A 900 after a failed SCRAM exchange confirms the account")
	func loggedInAfterFailedSCRAMIsBelieved() throws {
		let session = makeSession(
			configuration: ["nickname": "me", "usesSASL": true, "saslMechanismPreference": "SCRAM-SHA-256"],
			nicknamePassword: "secret"
		)
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try session.handleCapabilityOrAuthenticationRequest(message(
			":irc.example.net CAP * LS :sasl=SCRAM-SHA-256",
			on: session
		))
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * ACK :sasl", on: session))
		try receiveAuthenticationNumeric(":irc.example.net 904 me :SASL authentication failed", on: session)
		try #require(session.sasl.isNegotiating == false)

		#expect(session.sasl.exchange?.mechanism == nil)

		try receiveAuthenticationNumeric(
			":irc.example.net 900 me me!u@host account :You are now logged in as account",
			on: session
		)

		#expect(session.startup.authentication == .confirmed)
	}

	/// SASL usually finishes before 001, when the client has no nickname yet.
	@Test("A 900 before registration names the account whatever it calls the client", arguments: ["*", "me", "ME_"])
	func loggedInBeforeRegistrationNamesTheAccount(_ target: String) throws {
		let session = makeSession(
			configuration: ["nickname": "me", "usesSASL": true, "saslMechanismPreference": "PLAIN"],
			nicknamePassword: "secret"
		)
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		session.userNickname = "me"
		session.registration.nicknameRetry.sentNickname = "me_"
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * LS :sasl=PLAIN", on: session))
		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * ACK :sasl", on: session))

		try receiveAuthenticationNumeric(
			":irc.example.net 900 \(target) \(target)!u@host account :You are now logged in as account",
			on: session
		)
		#expect(session.identity.account == "account")
		try receiveAuthenticationNumeric(":irc.example.net 903 \(target) :SASL authentication successful", on: session)

		#expect(session.sasl.status == .succeeded(account: "account", mechanism: .plain))
	}

	@Test("A 900 for somebody else is not believed", arguments: [true, false])
	func loggedInForSomebodyElseIsIgnored(_ loggedIn: Bool) throws {
		let session = makeSession(configuration: ["nickname": "me"], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.userNickname = "me"
		if loggedIn {
			session.markAsLoggedIn()
		}

		for target in loggedIn ? ["*", "other"] : ["other"] {
			try receiveAuthenticationNumeric(
				":irc.example.net 900 \(target) \(target)!u@host account :You are now logged in as account",
				on: session
			)
		}

		#expect(session.identity.account == nil)
	}

	/// `PLAIN` sends the password as typed. On a connection that was meant to be
	/// encrypted and is not, it is left out; SCRAM, which never sends it, stays.
	@Test("PLAIN is withheld from a connection that lost the encryption it asked for", arguments: [true, false])
	func plainIsWithheldWithoutEncryption(_ serverPrefersTLS: Bool) throws {
		let session = makeSession(configuration: ["usesSASL": true], nicknamePassword: "secret")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		session.endpoints.current = ServerEndpoint(serverAddress: "irc.example.net", prefersSecuredConnection: serverPrefersTLS)

		try session.handleCapabilityOrAuthenticationRequest(message(":irc.example.net CAP * LS :sasl=PLAIN", on: session))

		#expect(capabilityCommands(of: session) == (serverPrefersTLS ? ["END"] : ["REQ sasl"]))
		#expect(session.selectSASLMechanism(fromOffered: ["PLAIN", "SCRAM-SHA-256"]))
		#expect(session.sasl.exchange?.mechanism == .scramSHA256)
		#expect(session.retrySASLNegotiation() == (serverPrefersTLS == false))
		let bodies = session.printedLines.compactMap { ($0 as? [String: Any])?["messageBody"] as? String }
		#expect(bodies.contains(ConnectionSafetyStrings.Credentials.withheldOverPlaintext) == serverPrefersTLS)
	}

	@Test("A changed configuration is what the next password read sees")
	func configurationChangeForgetsThePassword() {
		let session = makeSession(configuration: [:], nicknamePassword: "first")

		#expect(session.sessionNicknamePassword == "first")

		session.config.pendingNicknamePassword = .set("second")

		#expect(session.sessionNicknamePassword == "second")
	}
}
