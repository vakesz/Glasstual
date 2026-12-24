// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("SCRAM-SHA-256 client")
struct SCRAMClientTests {
	private let serverFirst =
		"r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"

	@Test("The client's first message names the user and the client nonce")
	func clientFirstMessage() {
		let session = exampleSession()

		#expect(session.clientFirstMessage == "n,,n=user,r=rOprNGfwEbeRWgbNEkqO")
		#expect(session.state == .sentClientFirst)
	}

	@Test("The client's final message matches the RFC 7677 test vector")
	func clientFinalMessageMatchesRFC7677Vector() async throws {
		let session = exampleSession()
		_ = session.clientFirstMessage

		let clientFinal = try await session.clientFinalMessage(forServerFirstMessage: serverFirst)
		let expected =
			"c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ="

		#expect(clientFinal == expected)
	}

	@Test("The right server signature authenticates the exchange")
	func verifyServerFinalMessageSucceedsForCorrectSignature() async throws {
		let session = exampleSession()
		_ = session.clientFirstMessage
		_ = try await session.clientFinalMessage(forServerFirstMessage: serverFirst)

		try session.verifyServerFinalMessage("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=")

		#expect(session.state == .authenticated)
	}

	@Test("A wrong server signature fails the exchange")
	func verifyServerFinalMessageRejectsWrongSignature() async throws {
		let session = exampleSession()
		_ = session.clientFirstMessage
		_ = try await session.clientFinalMessage(forServerFirstMessage: serverFirst)

		let error = #expect(throws: SCRAMClientError.self) {
			try session.verifyServerFinalMessage("v=7rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=")
		}

		#expect(error?.code == .serverSignatureMismatch)
		#expect(session.state == .failed)
	}

	@Test("The server nonce has to begin with the client nonce")
	func serverNonceMustBeginWithClientNonce() async {
		await expectFailure(
			for: "r=differentNonce,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096",
			code: .nonceMismatch
		)
	}

	@Test("An iteration count below the minimum is rejected")
	func iterationCountBelowMinimumIsRejected() async {
		await expectFailure(
			for: "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=1024",
			code: .iterationCountTooLow
		)
	}

	@Test("A server-first message that parses into nothing is rejected")
	func malformedServerFirstMessageIsRejected() async {
		await expectFailure(for: "nonsense", code: .malformedServerMessage)
	}

	@Test("The key is derived from the prepared password")
	func derivationReceivesThePreparedPassword() async throws {
		let (passwords, received) = AsyncStream<String>.makeStream()
		let session = SCRAMClient(
			username: "user",
			password: "\u{2168}\u{AD}\u{AA}",
			clientNonce: "rOprNGfwEbeRWgbNEkqO"
		) { password, _, _ in
			received.yield(password)
			received.finish()
			return Data([1])
		}
		_ = session.clientFirstMessage
		_ = try await session.clientFinalMessage(forServerFirstMessage: serverFirst)

		var derived: [String] = []
		for await password in passwords {
			derived.append(password)
		}
		#expect(derived == ["IXa"])
	}

	private func exampleSession() -> SCRAMClient {
		SCRAMClient(username: "user", password: "pencil", clientNonce: "rOprNGfwEbeRWgbNEkqO")
	}

	private func expectFailure(
		for serverMessage: String,
		code: SCRAMClientErrorCode,
		sourceLocation: SourceLocation = #_sourceLocation
	) async {
		let session = exampleSession()
		_ = session.clientFirstMessage

		let error = await #expect(throws: SCRAMClientError.self, sourceLocation: sourceLocation) {
			try await session.clientFinalMessage(forServerFirstMessage: serverMessage)
		}

		#expect(error?.code == code, sourceLocation: sourceLocation)
	}
}
