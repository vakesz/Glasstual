// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
struct SASLSessionTests {
	/// A mechanism that keeps a proof between the server's messages.
	enum ProvingMechanism: CaseIterable {
		case scram, ecdsa, oauth

		var mechanism: SASLMechanism {
			switch self {
			case .scram: .scramSHA256
			case .ecdsa: .ecdsaNIST256PChallenge
			case .oauth: .oauthBearer
			}
		}

		@MainActor var proof: SASLExchange.Proof {
			switch self {
			case .scram: .scram(SCRAMClient(username: "me", password: "secret"))
			case .ecdsa: .ecdsa(.sentIdentity(ECDSAChallengeClient(
					privateKey: P256.Signing.PrivateKey(), authorizationIdentity: "me"
				)))
			case .oauth: .oauth(.sentInitialResponse)
			}
		}
	}

	private func session(running mechanism: ProvingMechanism) -> SASLSession {
		var session = SASLSession()
		session.begin(mechanism.mechanism, phase: .registration)
		session.exchange?.isRunning = true
		session.exchange?.proof = mechanism.proof
		session.scramTask = Task { try? await Task.sleep(for: .seconds(60)) }
		return session
	}

	@Test("Ending the exchange drops its proof and cancels the derivation", arguments: ProvingMechanism.allCases)
	func endingClearsTheExchange(_ mechanism: ProvingMechanism) throws {
		var session = session(running: mechanism)
		let task = try #require(session.scramTask)
		session.exchange?.incomingPayload = "partial"

		let ended = session.endExchange()

		#expect(ended?.mechanism == mechanism.mechanism)
		#expect(ended?.incomingPayload == "partial")
		#expect(session.exchange == nil)
		#expect(session.isNegotiating == false)
		#expect(session.scramTask == nil)
		#expect(task.isCancelled)
	}

	@Test("The next exchange starts with nothing of the refused one")
	func beginningReplacesTheExchange() throws {
		var session = session(running: .scram)
		let task = try #require(session.scramTask)

		session.begin(.plain, phase: .reauthentication(wasIdentified: true, explicit: nil))

		let exchange = try #require(session.exchange)
		#expect(task.isCancelled)
		#expect(exchange.mechanism == .plain)
		#expect(exchange.phase == .reauthentication(wasIdentified: true, explicit: nil))
		#expect(exchange.scramClient == nil)
		#expect(session.isNegotiating == false, "A chosen mechanism is not running until it is named to the server")
	}

	@Test("Storing a payload leaves the running derivation alone")
	func storingAPayloadKeepsTheDerivation() throws {
		var session = session(running: .scram)
		let task = try #require(session.scramTask)
		defer { task.cancel() }

		session.exchange?.incomingPayload = "partial"

		#expect(session.scramTask != nil)
		#expect(task.isCancelled == false)
		#expect(session.isNegotiating)
	}

	@Test("Teardown forgets what the connection established")
	func teardownForgetsTheConnection() throws {
		var session = session(running: .scram)
		let task = try #require(session.scramTask)
		session.offeredMechanisms = ["PLAIN"]
		session.triedMechanisms = [.plain]
		session.signIn = SASLSignIn(mechanism: .plain, disclosedSecret: .password(username: "me", password: "secret"))
		session.pendingReauthentication = SASLReauthenticationRequest(explicit: nil)
		session.status = .inProgress(.scramSHA256)

		session.resetForTeardown()

		#expect(task.isCancelled)
		#expect(session.exchange == nil)
		#expect(session.offeredMechanisms == nil)
		#expect(session.triedMechanisms.isEmpty)
		#expect(session.signIn == nil)
		#expect(session.pendingReauthentication == nil)
		#expect(session.status == .idle)
	}
}
