// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// IRCv3 `sasl-3.2`, and when it holds back `CAP END`.
@Suite("IRCv3 SASL negotiation")
@MainActor
struct IRCSpecSASLNegotiationTests {
	private func session(nickname: String = "me", password: String? = nil) -> TestServerSession {
		TestServerSession(
			configDictionary: ["nickname": nickname, "username": nickname],
			nicknamePassword: password,
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
	}

	private func receive(_ line: String, on session: TestServerSession) throws {
		let message = try #require(Message(line: line, on: session))

		session.handleCapabilityOrAuthenticationRequest(message)
	}

	/// Drives the authentication numeric handler the way `receiveNumericReply`
	/// routes to it.
	private func handleAuthentication(_ message: Message, on session: TestServerSession) throws {
		let numeric = try #require(ServerNumeric(rawValue: message.commandNumeric))

		#expect(numeric.group == .authentication)

		session.handleAuthenticationTrackingNumeric(numeric, message: message, shouldPrint: false)
	}

	private func capabilityCommands(of session: TestServerSession) -> [String] {
		session.sentCapabilityCommands.compactMap { $0 as? String }
	}

	@Test("Successful SASL results do not apply the failure policy", arguments: [903, 907])
	func successfulSASLResult(_ numeric: Int) throws {
		let session = TestServerSession(
			configDictionary: ["disconnectOnSASLFailure": true], nicknamePassword: "secret",
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
		session.setConnectionTransportForTesting(.connected)
		try receive("CAP * LS :sasl=PLAIN", on: session)
		try receive("CAP me ACK :sasl", on: session)
		let result = try #require(Message(line: ":irc.example.net \(numeric) me :Authenticated", on: session))
		try handleAuthentication(result, on: session)
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL))
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation) == false)
		#expect(session.isQuitting == false)
		#expect(capabilityCommands(of: session).last == "END")
	}

	@Test("All terminal SASL failures use the configured policy", arguments: [902, 904, 905, 906], [true, false])
	func terminalSASLFailurePolicy(_ numeric: Int, _ disconnect: Bool) throws {
		let session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me", "disconnectOnSASLFailure": disconnect],
			nicknamePassword: "secret",
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
		session.setConnectionTransportForTesting(.connected)
		try receive("CAP * LS :sasl=PLAIN", on: session)
		try receive("CAP me ACK :sasl", on: session)
		let result = try #require(Message(line: ":irc.example.net \(numeric) me PLAIN :Failed", on: session))
		try handleAuthentication(result, on: session)
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation) == false)
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL) == false)
		#expect(session.isQuitting == disconnect)
		#expect(capabilityCommands(of: session).contains("END") == !disconnect)
		#expect(session.sasl.incomingPayload == nil)
		#expect(session.sasl.scramSession == nil)
	}

	@Test("SCRAM integrity failures use the same terminal policy", arguments: [900, 903, 907, 0], [true, false])
	func scramIntegrityFailurePolicy(_ numeric: Int, _ disconnect: Bool) throws {
		let session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me", "disconnectOnSASLFailure": disconnect],
			nicknamePassword: "secret",
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
		session.setConnectionTransportForTesting(.connected)
		try receive("CAP * LS :sasl=SCRAM-SHA-256,PLAIN", on: session)
		try receive("CAP me ACK :sasl", on: session)
		try receive("AUTHENTICATE +", on: session)
		if numeric == 0 {
			try receive("AUTHENTICATE !not-base64!", on: session)
		} else {
			let result = try #require(Message(
				line: ":irc.example.net \(numeric) me me!u@h account :Authenticated",
				on: session
			))
			try handleAuthentication(result, on: session)
		}
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation) == false)
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL) == false)
		#expect(session.isQuitting == disconnect)
		#expect(capabilityCommands(of: session).contains("END") == !disconnect)
		#expect(session.sentLines.contains("AUTHENTICATE *"))

		// The server's response to our abort cannot retry PLAIN or resume twice.
		let aborted = try #require(Message(line: ":irc.example.net 906 me :Aborted", on: session))
		try handleAuthentication(aborted, on: session)
		#expect(capabilityCommands(of: session).filter { $0 == "END" }.count == (disconnect ? 0 : 1))
		#expect(session.sentLines.contains("AUTHENTICATE PLAIN") == false)
	}

	/// sasl-3.2: "Sessions... MUST NOT send CAP END until the authentication
	/// exchange has completed." Requesting `sasl` therefore pauses the queue.
	@Test("sasl-3.2: CAP END waits for the authentication exchange")
	func capabilityEndWaitsForSASL() throws {
		let session = session(password: "hunter2")

		try receive(":irc.example.net CAP * LS :sasl=PLAIN,EXTERNAL", on: session)

		#expect(capabilityCommands(of: session) == ["REQ sasl"])

		try receive(":irc.example.net CAP me ACK :sasl", on: session)

		#expect(session.isCapabilityEnabled(.isInSASLNegotiation))
		#expect(capabilityCommands(of: session) == ["REQ sasl"])

		let result = try #require(Message(line: ":irc.example.net 903 me :SASL authentication successful", on: session))
		try handleAuthentication(result, on: session)

		#expect(capabilityCommands(of: session) == ["REQ sasl", "END"])
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation) == false)
	}

	/// sasl-3.2: a session with no way to authenticate must not ask for `sasl`
	/// and must not stall registration waiting for an exchange that will never
	/// start.
	@Test("sasl-3.2: SASL is skipped when no offered mechanism is usable")
	func saslIsSkippedWithoutAUsableMechanism() throws {
		let session = session(password: "hunter2")

		try receive(":irc.example.net CAP * LS :sasl=GSSAPI,ANONYMOUS", on: session)

		#expect(capabilityCommands(of: session) == ["END"])
	}

	/// sasl-3.2: the mechanism list in the `sasl` value is advisory, and the
	/// session picks the strongest mechanism it shares with the server.
	@Test("sasl-3.2: mechanism selection prefers the strongest shared mechanism")
	func mechanismSelectionPrefersTheStrongest() {
		#expect(
			SASLPolicy.nextMechanism(
				from: [.scramSHA256, .plain],
				offered: ["PLAIN", "SCRAM-SHA-256"],
				tried: []
			) == .scramSHA256
		)
		#expect(
			SASLPolicy.nextMechanism(
				from: [.scramSHA256, .plain],
				offered: ["PLAIN"],
				tried: []
			) == .plain
		)
		#expect(
			SASLPolicy.nextMechanism(
				from: [.scramSHA256, .plain],
				offered: ["PLAIN", "scram-sha-256"],
				tried: [.scramSHA256]
			) == .plain
		)
		#expect(
			SASLPolicy.nextMechanism(
				from: [.plain],
				offered: ["PLAIN"],
				tried: [.plain]
			) == nil
		)
	}

	/// sasl-3.2 §"The AUTHENTICATE command": the payload is base64 and is sent
	/// in chunks of at most 400 bytes. A chunk shorter than 400 ends the
	/// payload, so a payload that is an exact multiple of 400 needs a trailing
	/// `+` to say "that was all".
	@Test("sasl-3.2: the payload is chunked at 400 bytes")
	func saslPayloadIsChunkedAt400Bytes() {
		let short = SASLPolicy.wireChunks(for: "me\0me\0hunter2")

		#expect(short.count == 1)
		#expect(short[0] == Data("me\0me\0hunter2".utf8).base64EncodedString())

		// 300 bytes encode to exactly 400 base64 characters.
		let exact = SASLPolicy.wireChunks(for: String(repeating: "a", count: 300))

		#expect(exact.count == 2)
		#expect(exact[0].count == 400)
		#expect(exact[1] == "+")

		// 600 bytes encode to 800 characters: two full chunks, then the `+`.
		let twoFullChunks = SASLPolicy.wireChunks(for: String(repeating: "a", count: 600))

		#expect(twoFullChunks.count == 3)
		#expect(twoFullChunks[0].count == 400)
		#expect(twoFullChunks[1].count == 400)
		#expect(twoFullChunks[2] == "+")

		// 601 bytes encode to 804 characters, so the short last chunk ends it.
		let shortLastChunk = SASLPolicy.wireChunks(for: String(repeating: "a", count: 601))

		#expect(shortLastChunk.count == 3)
		#expect(shortLastChunk[0].count == 400)
		#expect(shortLastChunk[1].count == 400)
		#expect(shortLastChunk[2].count == 4)
	}

	/// sasl-3.2: "If the session wishes to send an empty response, it MUST send
	/// `AUTHENTICATE +`" — the mechanisms that carry no initial response, such
	/// as EXTERNAL, rely on this.
	@Test("sasl-3.2: an empty payload is sent as a single +")
	func emptyPayloadIsASinglePlus() {
		#expect(SASLPolicy.wireChunks(for: "") == ["+"])
	}

	/// sasl-3.2: EXTERNAL needs a client certificate; PLAIN needs a password.
	/// Offering a mechanism the session has no credential for would only earn a
	/// 904.
	@Test("sasl-3.2: the mechanism list follows the credentials the session holds")
	func mechanismListFollowsCredentials() {
		let anyTransport = SASLTransportAssurance.verifiedTLS
		#expect(
			SASLPolicy.supportedMechanisms(
				inventory: SASLCredentialInventory(hasClientCertificate: true, hasPassword: true),
				transport: anyTransport,
				withholdsAccountCredentials: false,
				preferred: nil
			) == [.external, .scramSHA512, .scramSHA256, .plain]
		)
		#expect(
			SASLPolicy.supportedMechanisms(
				inventory: SASLCredentialInventory(),
				transport: anyTransport,
				withholdsAccountCredentials: false,
				preferred: nil
			).isEmpty
		)
		#expect(
			SASLPolicy.supportedMechanisms(
				inventory: SASLCredentialInventory(
					hasClientCertificate: true,
					externalMechanismDisabled: true,
					hasPassword: true
				),
				transport: anyTransport,
				withholdsAccountCredentials: false,
				preferred: .plain
			) == [.plain, .scramSHA512, .scramSHA256]
		)
	}

	/// sasl-3.2: 902, 904, 905 and 906 all end the attempt; 903 and 907 mean
	/// the session is authenticated. The numerics table has to agree with the
	/// specification's assignment before any of the handling can be right.
	@Test("sasl-3.2: the authentication numerics")
	func saslNumericsMatchTheSpecification() {
		#expect(ServerNumeric.loggedin.rawValue == 900)
		#expect(ServerNumeric.loggedout.rawValue == 901)
		#expect(ServerNumeric.nicklocked.rawValue == 902)
		#expect(ServerNumeric.saslsuccess.rawValue == 903)
		#expect(ServerNumeric.saslfail.rawValue == 904)
		#expect(ServerNumeric.sasltoolong.rawValue == 905)
		#expect(ServerNumeric.saslaborted.rawValue == 906)
		#expect(ServerNumeric.saslalready.rawValue == 907)
		#expect(ServerNumeric.saslmechs.rawValue == 908)
	}

	/// The 9xx numerics sit outside the 400-596 error band, so they must not
	/// be routed to the generic error printer that would swallow them.
	@Test("sasl-3.2: the 9xx numerics are not generic error replies")
	func saslNumericsAreNotGenericErrors() {
		for numeric in UInt(900) ... UInt(908) {
			#expect(ServerNumeric.isErrorReply(numeric) == false)
		}
	}

	/// sasl-3.2 §"RPL_SASLMECHS": a 908 lists the mechanisms the server will
	/// accept and is followed by the 904 for the refused attempt. The 904 is
	/// what moves the session on, to one it has not tried yet; a retry sent on
	/// the 908 was ended by the 904 that belonged to the attempt before it.
	@Test("sasl-3.2: 908 then 904 drives a retry with an untried mechanism")
	func saslMechanismsNumericDrivesARetry() throws {
		let session = session(password: "hunter2")
		defer { session.stopAllTimers() }
		session.setConnectionTransportForTesting(.connected)
		try receive("CAP * LS :sasl=SCRAM-SHA-256,PLAIN", on: session)
		try receive("CAP me ACK :sasl", on: session)

		#expect(session.sasl.mechanism == .scramSHA256)

		let mechanisms = try #require(Message(line: ":irc.example.net 908 me PLAIN :Available mechanisms", on: session))
		let failure = try #require(Message(line: ":irc.example.net 904 me :SASL authentication failed", on: session))
		try handleAuthentication(mechanisms, on: session)
		#expect(session.sasl.mechanism == .scramSHA256)
		#expect(session.sentLines.contains("AUTHENTICATE PLAIN") == false)

		try handleAuthentication(failure, on: session)
		#expect(session.sasl.mechanism == .plain)
		#expect(session.sentLines.contains("AUTHENTICATE PLAIN"))
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation))
		#expect(capabilityCommands(of: session).contains("END") == false)

		try handleAuthentication(mechanisms, on: session)
		try handleAuthentication(failure, on: session)
		#expect(session.isCapabilityEnabled(.isInSASLNegotiation) == false)
		#expect(capabilityCommands(of: session).last == "END")
	}

	/// A reassembled payload cannot be allowed to grow without bound: a server
	/// that keeps sending 400-byte chunks would otherwise be free to exhaust
	/// memory during registration.
	@Test("sasl-3.2: the reassembly buffer is bounded")
	func reassemblyBufferIsBounded() {
		#expect(SASLPolicy.maximumPayloadLength == 16384)
	}
}
