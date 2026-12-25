// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
struct SCRAMClientHardeningTests {
	@Test("A duplicate challenge cannot revive a deriving exchange")
	func duplicateChallengeFailsTheSuspendedExchange() async throws {
		let (started, signal) = AsyncStream<Void>.makeStream()
		let (release, resume) = AsyncStream<Void>.makeStream()
		defer { resume.finish(); signal.finish() }
		let session = SCRAMClient(username: "user", password: "pencil",
		                          clientNonce: Self.nonce)
		{ password, salt, iterations in
			signal.yield()
			for await _ in release {
				break
			}
			return await SCRAMClient.pbkdf2Offloaded(password: password, salt: salt, iterations: iterations)
		}
		_ = session.clientFirstMessage
		let challenge = serverFirst(iterations: "4096")
		let first = Task { try await session.clientFinalMessage(forServerFirstMessage: challenge) }
		for await _ in started {
			break
		}
		#expect(session.state == .derivingClientFinal)
		await #expect(throws: SCRAMClientError.self) {
			try await session.clientFinalMessage(forServerFirstMessage: challenge)
		}
		resume.yield()
		await #expect(throws: SCRAMClientError.self) { try await first.value }
		#expect(session.state == .failed)
	}

	private static let nonce = "rOprNGfwEbeRWgbNEkqO"
	private static let combinedNonce = "rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0"
	private static let salt = "W22ZaJ0SNY7soEsUEjb6gQ=="

	private func exampleSession() -> SCRAMClient {
		SCRAMClient(username: "user", password: "pencil", clientNonce: Self.nonce)
	}

	private func serverFirst(iterations: String) -> String {
		"r=\(Self.combinedNonce),s=\(Self.salt),i=\(iterations)"
	}

	/// `i=5000000000` overflows `UInt32` and used to trap inside PBKDF2;
	/// `i=2000000000` was in range but ran for minutes on the main thread.
	@Test(arguments: ["5000000000", "2000000000", "600001", "99999999999999999999"])
	func excessiveIterationCountsAreRejected(_ iterations: String) async {
		let session = exampleSession()
		_ = session.clientFirstMessage

		let error = await #expect(throws: SCRAMClientError.self) {
			try await session.clientFinalMessage(forServerFirstMessage: serverFirst(iterations: iterations))
		}

		// A count that does not fit in `Int` fails the earlier malformed-message
		// check instead of the ceiling check.
		#expect(error?.code == (Int(iterations) == nil ? .malformedServerMessage : .iterationCountTooHigh))
	}

	@Test
	func iterationCountAtTheCeilingIsAccepted() async throws {
		let session = exampleSession()
		_ = session.clientFirstMessage

		_ = try await session.clientFinalMessage(forServerFirstMessage: serverFirst(iterations: "600000"))

		#expect(session.state == .sentClientFinal)
	}

	@Test
	func derivationRejectsIterationCountsOutsideUInt32() {
		#expect(SCRAMClient.pbkdf2(password: "pencil", salt: Data([1, 2, 3]), iterations: -1) == nil)
		#expect(
			SCRAMClient.pbkdf2(password: "pencil", salt: Data([1, 2, 3]), iterations: 5_000_000_000) == nil
		)
	}
}

@MainActor
struct ServerSessionSCRAMMutualAuthenticationTests {
	enum EndAction: CaseIterable {
		case saslReset, capabilityReset, retry, failure, abort, disconnect, termination
	}

	private func receive(_ line: String, on session: ServerSession) throws {
		try session.handleCapabilityOrAuthenticationRequest(#require(Message(line: line, on: session)))
	}

	/// Drives the authentication numeric handler the way `receiveNumericReply`
	/// routes to it.
	private func handleAuthentication(_ message: Message, on session: ServerSession) throws {
		let numeric = try #require(ServerNumeric(rawValue: message.commandNumeric))

		#expect(numeric.group == .authentication)

		session.handleAuthenticationTrackingNumeric(numeric, message: message, shouldPrint: false)
	}

	private static let challenge = Data(
		"r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096".utf8
	).base64EncodedString()

	/// A session whose SCRAM derivation has started and waits for the continuation.
	private func derivingClient(
		offering mechanisms: String = "SCRAM-SHA-256,PLAIN"
	) async throws -> (TestServerSession, AsyncStream<Void>.Continuation) {
		let session = TestServerSession(
			configDictionary: ["nickname": "user", "username": "user"], nicknamePassword: "pencil",
			fixture: ChatEnvironmentFixture(settings: ChatSettings())
		)
		session.socket = Connection(config: ConnectionConfig(), onSession: session)
		session.setConnectionTransportForTesting(.connected)
		let (started, signal) = AsyncStream<Void>.makeStream()
		let (release, resume) = AsyncStream<Void>.makeStream()
		session.sasl.makeSCRAMClient = { hash, username, password in
			SCRAMClient(hash: hash, username: username, password: password,
			            clientNonce: "rOprNGfwEbeRWgbNEkqO")
			{ password, salt, iterations in
				signal.yield()
				for await _ in release {
					break
				}
				return await SCRAMClient.pbkdf2Offloaded(password: password, salt: salt, iterations: iterations, hash: hash)
			}
		}
		try receive("CAP * LS :sasl=\(mechanisms)", on: session)
		try receive("CAP user ACK :sasl", on: session)
		try receive("AUTHENTICATE +", on: session)
		try receive("AUTHENTICATE \(Self.challenge)", on: session)
		_ = try #require(session.sasl.scramTask)
		for await _ in started {
			break
		}
		#expect(session.sasl.exchange?.scramClient?.state == .derivingClientFinal)
		return (session, resume)
	}

	@Test("The tracked wire exchange sends the RFC proof and verifies the server")
	func trackedExchangeCompletes() async throws {
		let (session, resume) = try await derivingClient()
		defer { resume.finish() }
		let task = try #require(session.sasl.scramTask)
		resume.yield()
		await task.value
		let proof = "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ="
		#expect(session.sentLines.lastObject as? String == "AUTHENTICATE \(Data(proof.utf8).base64EncodedString())")
		#expect(session.sasl.scramTask == nil)
		#expect(session.sasl.exchange?.scramClient?.state == .sentClientFinal)
		let verified = Data("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=".utf8).base64EncodedString()
		try receive("AUTHENTICATE \(verified)", on: session)
		#expect(session.sasl.exchange?.scramClient?.state == .authenticated)
		let result = try #require(Message(line: ":server 903 user :Authenticated", on: session))
		try handleAuthentication(result, on: session)
		#expect(session.isCapabilityEnabled(.isIdentifiedWithSASL))
	}

	@Test("Session endings cancel suspended SCRAM without sending its result", arguments: EndAction.allCases)
	func sessionEndCancelsDerivation(_ action: EndAction) async throws {
		let (session, resume) = try await derivingClient()
		let task = try #require(session.sasl.scramTask)
		defer { resume.finish() }
		switch action {
		case .saslReset: session.sasl.reset()
		case .capabilityReset: session.resetCapabilityNegotiation()
		case .retry:
			let message = try #require(Message(line: ":server 904 user :Failed", on: session))
			try handleAuthentication(message, on: session)
			#expect(session.sasl.exchange?.mechanism == .plain)
			#expect(session.sasl.isNegotiating)
		case .failure:
			let message = try #require(Message(line: ":server 902 user :Locked", on: session))
			try handleAuthentication(message, on: session)
		case .abort: try receive("AUTHENTICATE !invalid!", on: session)
		case .disconnect: session.disconnect()
		case .termination: session.isTerminating = true
		}
		#expect(task.isCancelled)
		#expect(session.sasl.scramTask == nil)
		let sent = session.sentLines.compactMap { $0 as? String }
		resume.yield()
		await task.value
		#expect(session.sentLines.compactMap { $0 as? String } == sent)
	}

	@Test("A suspended SCRAM result cannot reach a replacement connection")
	func replacementConnectionRejectsOldResult() async throws {
		let (session, resume) = try await derivingClient()
		let task = try #require(session.sasl.scramTask)
		defer { resume.finish() }
		session.socket = Connection(config: ConnectionConfig(), onSession: session)
		let sent = session.sentLines.compactMap { $0 as? String }
		resume.yield()
		await task.value
		#expect(session.sentLines.compactMap { $0 as? String } == sent)
		#expect(session.sasl.scramTask == nil)
	}

	@Test("A retired exchange cannot send or clear a replacement exchange's task")
	func replacementExchangeKeepsItsTask() async throws {
		let (session, resume) = try await derivingClient(offering: "SCRAM-SHA-512,SCRAM-SHA-256")
		let retired = try #require(session.sasl.scramTask)
		defer { resume.finish() }
		/* The refusal starts the next mechanism, whose derivation waits too. */
		let (held, letGo) = AsyncStream<Void>.makeStream()
		defer { letGo.finish() }
		let replacement = SCRAMClient(username: "user", password: "pencil", clientNonce: "rOprNGfwEbeRWgbNEkqO") { _, _, _ in
			for await _ in held {
				break
			}
			return nil
		}
		session.sasl.makeSCRAMClient = { _, _, _ in replacement }
		let refusal = try #require(Message(line: ":server 904 user :Failed", on: session))
		try handleAuthentication(refusal, on: session)
		try receive("AUTHENTICATE +", on: session)
		try receive("AUTHENTICATE \(Self.challenge)", on: session)
		let pending = try #require(session.sasl.scramTask)
		defer { session.sasl.reset() }
		let sent = session.sentLines.compactMap { $0 as? String }
		resume.yield()
		await retired.value
		#expect(retired.isCancelled)
		#expect(session.sasl.exchange?.scramClient === replacement)
		#expect(session.sasl.scramTask != nil)
		#expect(pending.isCancelled == false)
		#expect(session.sentLines.compactMap { $0 as? String } == sent)
	}

	@Test("A second wire challenge aborts rather than launching another derivation")
	func duplicateWireChallengeAborts() async throws {
		let (session, resume) = try await derivingClient()
		let task = try #require(session.sasl.scramTask)
		defer { resume.finish() }
		let challenge = Data("r=nonce-server,s=c2FsdA==,i=4096".utf8).base64EncodedString()
		try receive("AUTHENTICATE \(challenge)", on: session)
		#expect(task.isCancelled)
		#expect(session.sasl.scramTask == nil)
		#expect(session.sentLines.contains("AUTHENTICATE *"))
		let sent = session.sentLines.compactMap { $0 as? String }
		resume.yield()
		await task.value
		#expect(session.sentLines.compactMap { $0 as? String } == sent)
	}
}
