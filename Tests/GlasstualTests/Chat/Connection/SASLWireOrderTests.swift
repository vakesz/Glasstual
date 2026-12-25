// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import CryptoKit
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

/** Whole SASL exchanges driven by server lines, with everything the session
 did in answer read back in one order: what it sent, what it printed and when
 its exchange status changed. */
@MainActor
@Suite("SASL exchanges on the wire", .timeLimit(.minutes(1)))
struct SASLWireOrderTests {
	private static let password = "secret"
	private static let token = "vF9dft4qmT"
	private static let host = "irc.example.test"

	// MARK: - Each mechanism

	@Test("PLAIN signs in before CAP END")
	func plainSignsIn() throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }

		try log.offer("PLAIN")
		try log.receive("AUTHENTICATE +")
		try log.receive(":irc.example.test 900 me me!u@h account :Logged in")
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE PLAIN",
			"AUTHENTICATE <PLAIN response>",
			"reply 900",
			"reply 903", "status succeeded account PLAIN", "CAP END",
		])
		#expect(log.session.isCapabilityEnabled(.isIdentifiedWithSASL))
	}

	@Test("EXTERNAL answers with an empty response, so the certificate signs in")
	func externalSignsIn() async throws {
		let log = try await SASLExchangeLog(session: securedSession(hasClientCertificate: true))
		defer { log.session.stopAllTimers() }

		try log.offer("EXTERNAL,PLAIN")
		try log.receive("AUTHENTICATE +")
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE EXTERNAL", "AUTHENTICATE +",
			"reply 903", "status succeeded - EXTERNAL", "CAP END",
		])
	}

	@Test("A certificate the account does not know falls back to the password")
	func externalFallsBack() async throws {
		let log = try await SASLExchangeLog(session: securedSession(hasClientCertificate: true))
		defer { log.session.stopAllTimers() }

		try log.offer("EXTERNAL,PLAIN")
		try log.receive("AUTHENTICATE +")
		try log.receive(":irc.example.test 904 me :Refused")
		try log.receive("AUTHENTICATE +")
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE EXTERNAL", "AUTHENTICATE +",
			"reply 904", "AUTHENTICATE PLAIN",
			"AUTHENTICATE <PLAIN response>",
			"reply 903", "status succeeded - PLAIN", "CAP END",
		])
	}

	@Test("SCRAM proves the password, verifies the server and only then signs in")
	func scramSignsIn() async throws {
		let log = try await SASLExchangeLog(session: securedSession())
		defer { log.session.stopAllTimers() }
		try log.offer("SCRAM-SHA-256")
		try log.receive("AUTHENTICATE +")

		let server = try SCRAMServerDouble(clientFirst: #require(log.lastPayload), password: Self.password)
		try log.receive("AUTHENTICATE \(server.firstMessage)")
		try await Eventually.until("the SCRAM proof") { log.payloads.count == 2 }
		try log.receive("AUTHENTICATE \(server.finalMessage(answering: #require(log.lastPayload)))")
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE SCRAM-SHA-256",
			"AUTHENTICATE <payload>", "AUTHENTICATE <payload>", "AUTHENTICATE +",
			"reply 903", "status succeeded - SCRAM-SHA-256", "CAP END",
		])
	}

	@Test("A success the SCRAM exchange did not back up is aborted", arguments: [
		":irc.example.test 900 me me!u@h account :Logged in", ":irc.example.test 903 me :Authenticated",
	])
	func unverifiedSuccessIsAborted(_ success: String) throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }
		try log.offer("SCRAM-SHA-256")
		try log.receive("AUTHENTICATE +")
		log.clear()

		try log.receive(success)

		#expect(log.events.suffix(3) == [
			"print \(String(localized: .IRC.saslScramAuthenticationFailedTheServerDidNot))",
			"AUTHENTICATE *", "CAP END",
		])
		#expect(log.session.identity.account == nil)
		#expect(log.session.isCapabilityEnabled(.isIdentifiedWithSASL) == false)
	}

	@Test("OAUTHBEARER sends the token once and falls back after its rejection")
	func bearerTokenFallsBack() async throws {
		let session = try await securedSession()
		session.config.pendingSASLBearerToken = .set(Self.token)
		let log = SASLExchangeLog(session: session)
		defer { session.stopAllTimers() }

		try log.offer("OAUTHBEARER,PLAIN")
		try log.receive("AUTHENTICATE +")
		try log.receive("AUTHENTICATE \(Data(#"{"status":"invalid_token"}"#.utf8).base64EncodedString())")
		try log.receive(":irc.example.test 904 me :Refused")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE OAUTHBEARER", "AUTHENTICATE <OAUTHBEARER response>",
			"AUTHENTICATE <OAUTHBEARER acknowledgement>",
			"reply 904",
			"print \(ConnectionSafetyStrings.SASL.oauthTokenRejected(status: "invalid_token"))",
			"AUTHENTICATE PLAIN",
		])
	}

	@Test("ECDSA names the account, signs the challenge and signs in")
	func ecdsaSignsIn() throws {
		let key = P256.Signing.PrivateKey()
		let log = SASLExchangeLog(session: session(signingKey: key))
		defer { log.session.stopAllTimers() }
		let challenge = Data(repeating: 7, count: ECDSAChallengeClient.challengeLength)

		try log.offer("ECDSA-NIST256P-CHALLENGE")
		try log.receive("AUTHENTICATE +")
		#expect(log.lastPayload == Data("me".utf8).base64EncodedString())
		try log.receive("AUTHENTICATE \(challenge.base64EncodedString())")
		let signature = try #require(log.lastPayload.flatMap { Data(base64Encoded: $0) })
		#expect(throws: Never.self) { try P256.Signing.ECDSASignature(derRepresentation: signature) }
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE ECDSA-NIST256P-CHALLENGE",
			"AUTHENTICATE <payload>", "AUTHENTICATE <payload>",
			"reply 903", "status succeeded - ECDSA-NIST256P-CHALLENGE", "CAP END",
		])
	}

	@Test("ECDSA signs one challenge and aborts on anything else", arguments: [true, false])
	func ecdsaAborts(afterSigning: Bool) throws {
		let log = SASLExchangeLog(session: session(signingKey: P256.Signing.PrivateKey()))
		defer { log.session.stopAllTimers() }
		let challenge = Data(repeating: 7, count: ECDSAChallengeClient.challengeLength).base64EncodedString()
		try log.offer("ECDSA-NIST256P-CHALLENGE")
		try log.receive("AUTHENTICATE +")
		if afterSigning {
			try log.receive("AUTHENTICATE \(challenge)")
		}
		log.clear()

		try log.receive("AUTHENTICATE \(afterSigning ? challenge : "c2hvcnQ=")")

		#expect(log.events == [
			"print \(ConnectionSafetyStrings.SASL.ecdsaChallengeInvalid)", "AUTHENTICATE *", "CAP END",
		])
	}

	// MARK: - How an exchange ends early

	@Test("Every refused mechanism is followed by the next, and CAP END by the last")
	func refusalsWalkTheMechanisms() throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }

		try log.offer("SCRAM-SHA-512,SCRAM-SHA-256,PLAIN")
		try log.receive(":irc.example.test 904 me :Refused")
		try log.receive(":irc.example.test 908 me PLAIN :Available")
		try log.receive(":irc.example.test 904 me :Refused")
		try log.receive(":irc.example.test 904 me :Refused")
		try log.receive(":irc.example.test 904 me :Refused")

		#expect(log.events == [
			"CAP REQ sasl", "AUTHENTICATE SCRAM-SHA-512",
			"reply 904", "AUTHENTICATE SCRAM-SHA-256",
			"reply 908", "reply 904", "AUTHENTICATE PLAIN",
			"reply 904", "CAP END",
			"reply 904",
		])
	}

	@Test("The deadline aborts the exchange before CAP END")
	func deadlineAborts() throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }
		try log.offer("PLAIN")
		log.clear()

		log.session.sasl.deadlinePassed()

		#expect(log.events == ["print \(ConnectionSafetyStrings.SASL.timedOut)", "AUTHENTICATE *", "CAP END"])
	}

	@Test("A failure that disconnects ends nothing else")
	func failureDisconnects() throws {
		let session = session()
		session.config.disconnectOnSASLFailure = true
		let log = SASLExchangeLog(session: session)
		defer { session.stopAllTimers() }
		try log.offer("PLAIN")
		log.clear()

		try log.receive(":irc.example.test 904 me :Refused")

		#expect(log.events == [
			"reply 904", "print \(String(localized: .IRC.saslAuthenticationFailedDisconnecting))",
		])
		#expect(session.isQuitting)
	}

	@Test("Withdrawing sasl in the middle of the exchange ends it and negotiation")
	func withdrawalEndsTheExchange() throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }
		try log.offer("PLAIN")
		log.clear()

		try log.receive(":irc.example.test CAP * DEL :sasl")
		try log.receive("AUTHENTICATE +")

		#expect(log.events == ["CAP END"])
	}

	@Test("A connection that ends in the middle sends nothing more, and the next starts afresh")
	func closingEndsTheExchange() throws {
		let log = SASLExchangeLog(session: session())
		defer { log.session.stopAllTimers() }
		try log.offer("SCRAM-SHA-256,PLAIN")
		try log.receive(":irc.example.test 904 me :Refused")
		log.clear()

		log.session.changeStateOff()
		log.session.setConnectionTransportForTesting(.connected)
		try log.receive("AUTHENTICATE +")
		#expect(log.events.filter { $0.hasPrefix("print") == false }.isEmpty)
		#expect(log.session.sasl.status == .idle)

		log.clear()
		try log.offer("SCRAM-SHA-256,PLAIN")
		#expect(log.events == ["CAP REQ sasl", "AUTHENTICATE SCRAM-SHA-256"])
	}

	// MARK: - Withheld credentials

	@Test("A declined question aborts PLAIN and lets registration finish")
	func declinedConsentAborts() async throws {
		let session = try await securedSession(validated: false)
		session.recordedOutput.responseAnswer = .default
		let log = SASLExchangeLog(session: session)
		defer { session.stopAllTimers() }

		try log.offer("PLAIN")
		try log.receive("AUTHENTICATE +")
		#expect(log.events == ["CAP REQ sasl", "AUTHENTICATE PLAIN"])
		try await Eventually.until("the answer") { log.events.last == "CAP END" }

		#expect(log.events.suffix(3) == [
			"print \(ConnectionSafetyStrings.Credentials.withheldUnverifiedCertificate)", "AUTHENTICATE *", "CAP END",
		])
		#expect(session.recordedOutput.responseRequests.count == 1)
	}

	@Test("An answer given after the exchange ended sends nothing")
	func lateConsentSendsNothing() async throws {
		let session = try await securedSession(validated: false)
		session.recordedOutput.responseAnswer = .alternate
		let log = SASLExchangeLog(session: session)
		defer { session.stopAllTimers() }
		try log.offer("PLAIN")
		try log.receive("AUTHENTICATE +")

		try log.receive(":irc.example.test 902 me :Locked")
		log.clear()
		try await Eventually.until("the answer") { session.hasCredentialConsent }

		#expect(log.events.isEmpty)
	}

	@Test("A refusal given after another mechanism took over leaves that one running")
	func lateRefusalKeepsTheNextMechanism() async throws {
		let session = try await securedSession(validated: false)
		session.config.saslMechanismPreference = .plain
		session.recordedOutput.answersManually = true
		let log = SASLExchangeLog(session: session)
		defer { session.stopAllTimers() }
		try log.offer("SCRAM-SHA-256,PLAIN")
		try log.receive("AUTHENTICATE +")
		try await Eventually.until("the question") { !session.recordedOutput.presentedAlertCompletions.isEmpty }
		try log.receive(":irc.example.test 904 me :Refused")
		#expect(log.events.suffix(2) == ["reply 904", "AUTHENTICATE SCRAM-SHA-256"])
		log.clear()

		let answer = try #require(session.recordedOutput.presentedAlertCompletions.first)
		answer(AlertOutcome(response: .default, isSuppressed: false))
		try await Eventually.until("the answer to be handled") { session.scheduled.confirmations.isEmpty }

		#expect(log.events.isEmpty)
		#expect(session.sasl.isNegotiating)
	}

	// MARK: - Signing in again

	@Test("Signing in again reports each step without touching negotiation")
	func reauthenticationSucceeds() throws {
		let log = SASLExchangeLog(session: registeredSession())
		defer { log.session.stopAllTimers() }

		log.session.sendCommand("sasl auth plain", completeTarget: false)
		try log.receive("AUTHENTICATE +")
		try log.receive(":irc.example.test 900 me me!u@h new :Logged in")
		try log.receive(":irc.example.test 903 me :Authenticated")

		#expect(log.events == [
			"AUTHENTICATE PLAIN",
			"print \(String(localized: .IRC.saslReauthenticationStarted("PLAIN")))", "status inProgress PLAIN",
			"AUTHENTICATE <PLAIN response>",
			"reply 900", "reply 903",
			"print \(String(localized: .IRC.saslReauthenticationSucceeded("new", "PLAIN")))",
			"status succeeded new PLAIN",
		])
		#expect(log.session.isCapabilityEnabled(.isIdentifiedWithSASL))
	}

	@Test("Signing in again falls back, and the last refusal keeps the old account")
	func reauthenticationFails() throws {
		let log = SASLExchangeLog(session: registeredSession())
		defer { log.session.stopAllTimers() }

		log.session.sendCommand("sasl auth", completeTarget: false)
		log.clear()
		try log.receive(":irc.example.test 904 me :Refused")
		try log.receive(":irc.example.test 904 me :Refused")

		let text = String(localized: .IRC.saslReauthenticationFailedKeptAccount("old"))
		#expect(log.events == [
			"reply 904", "AUTHENTICATE PLAIN",
			"reply 904", "print \(text)", "status failed \(text)",
		])
		#expect(log.session.isCapabilityEnabled(.isIdentifiedWithSASL))
		#expect(log.session.identity.account == "old")
	}

	// MARK: - Sessions

	private func session(signingKey: P256.Signing.PrivateKey? = nil) -> TestServerSession {
		let session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me", "usesSASL": true],
			nicknamePassword: Self.password
		)
		if let signingKey {
			session.config.pendingSASLSigningKey = .set(ECDSASigningKey.storedRepresentation(of: signingKey))
		}
		session.userNickname = "me"
		session.setConnectionTransportForTesting(.connected)
		return session
	}

	private func registeredSession() -> TestServerSession {
		let session = session()
		session.capabilityNegotiation.offer("sasl", values: ["SCRAM-SHA-256", "PLAIN"])
		_ = session.capabilityNegotiation.acknowledge("sasl")
		session.markAsLoggedIn()
		session.enableCapability(.isIdentifiedWithSASL)
		session.identity.account = "old"
		return session
	}

	private func securedSession(
		validated: Bool = true,
		hasClientCertificate: Bool = false
	) async throws -> TestServerSession {
		let session = session()
		var config = ConnectionConfig()
		config.serverAddress = Self.host
		config.serverPort = 6697
		config.connectionShouldValidateCertificateChain = validated
		config.identityClientSideCertificate = hasClientCertificate ? Data("a keychain reference".utf8) : nil
		let connection = Connection(config: config, onSession: session)
		session.socket = connection
		connection.callbackReceiver.didSecureConnection(
			withProtocolType: .TLSv13,
			cipherSuite: tlsCipherSuiteUnknown,
			leafCertificate: Data("a server certificate".utf8),
			assurance: validated ? .validated : .unverified
		)
		try await Eventually.until("TLS to come up") { connection.isSecured }
		return session
	}

	fileprivate static let payloadNames: [String: String] = [
		Data("me\0me\0\(password)".utf8).base64EncodedString(): "<PLAIN response>",
		Data("n,,\u{01}host=\(host)\u{01}port=6697\u{01}auth=Bearer \(token)\u{01}\u{01}".utf8).base64EncodedString():
			"<OAUTHBEARER response>",
		"AQ==": "<OAUTHBEARER acknowledgement>",
	]
}

/** What a session did, in order. A credential on the wire is named rather than
 shown, so a failing expectation prints none. */
@MainActor
private final class SASLExchangeLog {
	let session: TestServerSession
	private let notifications = NotificationSubscriptions()

	init(session: TestServerSession) {
		self.session = session
		session.forwardsProcessedMessages = true
		// `CAP` then goes out as a line too, beside `AUTHENTICATE`.
		session.forwardsSentLines = true
		session.linePrintObserver = { [weak session] request in
			// A numeric prints under its own command; its text is the server's.
			let command = request.command ?? ""
			let isReply = (Int(command) ?? 0) >= 900
			session?.sentLines.add(isReply ? "reply \(command)" : "print \(request.messageBody)")
		}
		notifications.observe(SASLExchangeStatusDidChange.self, of: session) { [weak session] _ in
			guard let session else { return }
			session.sentLines.add("status \(Self.describe(session.sasl.status))")
		}
	}

	var events: [String] {
		lines.map { line in
			guard let payload = Self.payload(of: line) else { return line }
			return "AUTHENTICATE \(SASLWireOrderTests.payloadNames[payload] ?? "<payload>")"
		}
	}

	/// The base64 responses sent, without mechanism names and control answers.
	var payloads: [String] {
		lines.compactMap(Self.payload(of:))
	}

	var lastPayload: String? {
		payloads.last
	}

	func clear() {
		session.sentLines.removeAllObjects()
	}

	func offer(_ mechanisms: String) throws {
		try receive(":irc.example.test CAP * LS :sasl=\(mechanisms)")
		try receive(":irc.example.test CAP * ACK :sasl")
	}

	func receive(_ line: String) throws {
		try session.processIncomingMessage(#require(Message(line: line, on: session)))
	}

	private var lines: [String] {
		session.sentLines.compactMap { $0 as? String }
	}

	private static func payload(of line: String) -> String? {
		guard line.hasPrefix("AUTHENTICATE ") else { return nil }
		let argument = String(line.dropFirst("AUTHENTICATE ".count))
		return argument == "+" || argument == "*" || SASLMechanism(wireName: argument) != nil ? nil : argument
	}

	private static func describe(_ status: SASLExchangeStatus) -> String {
		switch status {
		case .idle: "idle"
		case let .inProgress(mechanism): "inProgress \(mechanism.wireName)"
		case let .succeeded(account, mechanism): "succeeded \(account ?? "-") \(mechanism.wireName)"
		case let .failed(reason): "failed \(reason)"
		}
	}
}

/// The server's half of SCRAM-SHA-256 (RFC 5802), from the client's own messages.
private struct SCRAMServerDouble {
	private static let salt = Data("salt for a test".utf8)
	private let clientFirstBare: String
	private let serverFirst: String
	private let serverKey: Data

	init(clientFirst payload: String, password: String) throws {
		let clientFirst = try #require(Data(base64Encoded: payload).flatMap { String(data: $0, encoding: .utf8) })
		clientFirstBare = String(clientFirst.dropFirst("n,,".count))
		let nonce = try #require(SCRAMClient.parseAttributes(clientFirstBare)["r"])
		serverFirst = "r=\(nonce)server,s=\(Self.salt.base64EncodedString()),i=4096"
		let salted = try #require(SCRAMClient.pbkdf2(password: password, salt: Self.salt, iterations: 4096))
		serverKey = SCRAMHash.sha256.hmac(key: salted, message: Data("Server Key".utf8))
	}

	var firstMessage: String {
		Data(serverFirst.utf8).base64EncodedString()
	}

	func finalMessage(answering payload: String) throws -> String {
		let clientFinal = try #require(Data(base64Encoded: payload).flatMap { String(data: $0, encoding: .utf8) })
		let proof = try #require(clientFinal.range(of: ",p="))
		let exchange = [clientFirstBare, serverFirst, String(clientFinal[..<proof.lowerBound])].joined(separator: ",")
		let signature = SCRAMHash.sha256.hmac(key: serverKey, message: Data(exchange.utf8))
		return Data("v=\(signature.base64EncodedString())".utf8).base64EncodedString()
	}
}
