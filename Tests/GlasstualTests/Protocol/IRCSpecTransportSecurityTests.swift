// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// IRCv3 `sts` — Strict Transport Security. The capability's value is a
/// comma-separated key list, and what the session does with it depends on
/// whether the connection it arrived over was itself secure.
@Suite("IRCv3 STS")
@MainActor
struct IRCSpecTransportSecurityTests {
	private func store() -> STSPolicyStore {
		STSPolicyStore(userDefaults: UserDefaults(suiteName: "com.vakesz.glasstual.tests.sts.\(UUID().uuidString)"))
	}

	private func values(_ token: String) throws -> STSCapabilityValues {
		let offered = CapabilityRegistry.parseCapabilityList("sts=\(token)")
		let capabilityValues = try #require(offered["sts"])

		return try #require(STSCapabilityValues.values(fromCapabilityValues: capabilityValues))
	}

	// MARK: - The capability value

	/// `sts`: the value is `key[=value]` pairs joined by commas, and the keys
	/// are `duration`, `port` and `preload`.
	@Test("sts: duration, port and preload are read")
	func capabilityKeysAreRead() throws {
		let parsed = try values("duration=2592000,port=6697,preload")

		#expect(parsed.hasDuration)
		#expect(parsed.duration == 2_592_000)
		#expect(parsed.port == 6697)
		#expect(parsed.preload)
	}

	/// `sts`: "Sessions MUST ignore every key they do not understand", and a
	/// value made only of unknown keys says nothing at all.
	@Test("sts: unknown keys are ignored, and a value of only unknown keys is no offer")
	func unknownKeysAreIgnored() throws {
		let parsed = try values("duration=300,future-key=1")

		#expect(parsed.duration == 300)
		#expect(STSCapabilityValues.values(fromCapabilityValues: ["future-key=1"]) == nil)
		#expect(STSCapabilityValues.values(fromCapabilityValues: []) == nil)
	}

	/// A `duration` or `port` that is not a number is not a value the session
	/// can act on, and reading it as zero would silently clear a policy.
	@Test("sts: a non-numeric duration or port is not read")
	func nonNumericValuesAreNotRead() throws {
		let parsed = try values("duration=forever,port=six")

		#expect(parsed.hasDuration == false)
		#expect(parsed.port == 0)
	}

	/// A port outside the TCP range cannot be connected to.
	@Test("sts: a port outside the TCP range is discarded")
	func portsOutsideTheTCPRangeAreDiscarded() throws {
		#expect(try values("port=0,duration=1").port == 0)
		#expect(try values("port=65536,duration=1").port == 0)
		#expect(try values("port=65535,duration=1").port == 65535)
	}

	// MARK: - Acting on the offer

	/// `sts`: "If the session is not already connected securely ... it MUST
	/// close the connection and reconnect securely on the port given."
	@Test("sts: an offer over a cleartext connection upgrades it")
	func cleartextOffersUpgrade() throws {
		let action = try store().applyCapabilityValues(
			values("port=6697,duration=2592000"),
			forHost: "irc.example.net",
			connectedPort: 6667,
			transport: .irc,
			secured: false,
			certificateChainValidated: false
		)

		#expect(action == .upgrade(port: 6697))
	}

	/// The `duration` half of the offer means nothing over cleartext: only the
	/// port matters, because the policy is stored on the secure connection.
	@Test("sts: a cleartext offer with no port does nothing")
	func cleartextOffersWithoutAPortDoNothing() throws {
		let action = try store().applyCapabilityValues(
			values("duration=2592000"),
			forHost: "irc.example.net",
			connectedPort: 6667,
			transport: .irc,
			secured: false,
			certificateChainValidated: false
		)

		#expect(action == .none)
	}

	/// `sts`: a server may send `duration` to every client, and "clients that
	/// are not connected securely MUST ignore it". `duration=0` is how a server
	/// withdraws a policy, which a cleartext client has not stored, so the
	/// port still decides.
	@Test("sts: duration=0 over cleartext does not stop the upgrade")
	func cleartextZeroDurationStillUpgrades() throws {
		let action = try store().applyCapabilityValues(
			values("port=6697,duration=0"),
			forHost: "irc.example.net",
			connectedPort: 6667,
			transport: .irc,
			secured: false,
			certificateChainValidated: false
		)

		#expect(action == .upgrade(port: 6697))
	}

	@Test("sts: duration=0 with no port over cleartext does nothing")
	func cleartextZeroDurationWithoutAPortDoesNothing() throws {
		let action = try store().applyCapabilityValues(
			values("duration=0"),
			forHost: "irc.example.net",
			connectedPort: 6667,
			transport: .irc,
			secured: false,
			certificateChainValidated: false
		)

		#expect(action == .none)
	}

	@Test("sts: a cleartext offer still waits out an upgrade that just failed")
	func cleartextOfferWaitsOutAFailedUpgrade() throws {
		let store = store()

		store.noteUpgradeFailed(host: "irc.example.net", port: 6697)

		let action = try store.applyCapabilityValues(
			values("port=6697,duration=0"),
			forHost: "irc.example.net",
			connectedPort: 6667,
			transport: .irc,
			secured: false,
			certificateChainValidated: false
		)

		#expect(action == .upgradeWithheld(port: 6697))
	}

	/// `sts`: "Sessions MUST NOT save the policy if the connection's TLS
	/// certificate did not validate" — otherwise one clicked-through
	/// certificate pins the host.
	@Test("sts: a policy is not stored over an unvalidated certificate")
	func unvalidatedCertificatesStoreNoPolicy() throws {
		let policyStore = store()
		let action = try policyStore.applyCapabilityValues(
			values("duration=2592000,port=6697"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: false
		)

		#expect(action == .none)
		#expect(policyStore.policy(forHost: "irc.example.net") == nil)
	}

	/// `sts`: over a validated secure connection the policy is stored for the
	/// advertised duration, pinned to the port the session is already on.
	@Test("sts: a validated offer stores a policy")
	func validatedOffersStoreAPolicy() throws {
		let policyStore = store()
		let action = try policyStore.applyCapabilityValues(
			values("duration=2592000,port=6697"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		#expect(action == .stored(.port(6697)))

		let policy = try #require(policyStore.policy(forHost: "irc.example.net"))

		#expect(policy.scope == .port(6697))
		#expect(policy.isExpired == false)
		#expect(policyStore.enforcement(forHost: "irc.example.net") == .port(6697))
	}

	@Test("sts: an offer with no port pins the port already in use")
	func offersWithoutAPortPinTheCurrentPort() throws {
		let policyStore = store()
		let action = try policyStore.applyCapabilityValues(
			values("duration=2592000"),
			forHost: "irc.example.net",
			connectedPort: 7000,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		#expect(action == .stored(.port(7000)))
	}

	@Test("sts: a secure connection ignores a different advertised upgrade port")
	func secureOffersIgnoreUpgradePort() throws {
		let policyStore = store()
		let action = try policyStore.applyCapabilityValues(
			values("duration=300,port=6697"),
			forHost: "irc.example.net", connectedPort: 7000, transport: .irc,
			secured: true, certificateChainValidated: true
		)
		#expect(action == .stored(.port(7000)))
		#expect(policyStore.enforcement(forHost: "irc.example.net") == .port(7000))
	}

	/// `sts`: "A duration of 0 means the policy expires immediately", which is
	/// how a server withdraws one.
	@Test("sts: duration=0 withdraws a stored policy")
	func zeroDurationWithdrawsThePolicy() throws {
		let policyStore = store()

		_ = try policyStore.applyCapabilityValues(
			values("duration=2592000,port=6697"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		let action = try policyStore.applyCapabilityValues(
			values("duration=0"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		#expect(action == .cleared)
		#expect(policyStore.policy(forHost: "irc.example.net") == nil)
	}

	/// An offer with no `duration` at all is not a policy to store; only the
	/// upgrade half of the specification applies to it.
	@Test("sts: an offer with no duration stores nothing")
	func offersWithoutADurationStoreNothing() throws {
		let policyStore = store()
		let action = try policyStore.applyCapabilityValues(
			values("port=6697"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		#expect(action == .none)
		#expect(policyStore.policy(forHost: "irc.example.net") == nil)
	}

	/// Expiring sooner than advertised can permit a plaintext reconnect while
	/// the authenticated server's policy still requires TLS.
	@Test("sts: long advertised durations are not shortened", arguments: [63_072_000, 999_999_999])
	func longDurationsArePreserved(duration: Int) throws {
		let policyStore = store()
		let receivedAt = Date()

		_ = try policyStore.applyCapabilityValues(
			values("duration=\(duration),port=6697"),
			forHost: "irc.example.net",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		let policy = try #require(policyStore.policy(forHost: "irc.example.net"))

		#expect(policy.expiresAt >= receivedAt.addingTimeInterval(TimeInterval(duration)))
		#expect(policy.expiresAt <= Date(timeIntervalSinceNow: TimeInterval(duration)))
	}

	/// Host names are case-insensitive, so a policy stored for one spelling
	/// has to be found under any other.
	@Test("sts: a stored policy is found whatever the host's case")
	func storedPoliciesAreFoundCaseInsensitively() throws {
		let policyStore = store()

		_ = try policyStore.applyCapabilityValues(
			values("duration=2592000,port=6697"),
			forHost: "IRC.Example.NET",
			connectedPort: 6697,
			transport: .irc,
			secured: true,
			certificateChainValidated: true
		)

		#expect(policyStore.policy(forHost: "irc.example.net") != nil)
		#expect(policyStore.enforcement(forHost: "IRC.EXAMPLE.NET") == .port(6697))

		/* Withdrawal has to fold the host the same way, or a policy could be
		 stored under one spelling and be unremovable under another. */
		policyStore.removePolicy(forHost: "irc.EXAMPLE.net")

		#expect(policyStore.policy(forHost: "irc.example.net") == nil)
	}

	/// An expired policy no longer pins anything.
	@Test("sts: an expired policy is not enforced")
	func expiredPoliciesAreNotEnforced() {
		let policyStore = store()
		let expired = STSPolicy(port: 6697, expiresAt: Date(timeIntervalSinceNow: -1), preload: false)

		policyStore.setPolicy(expired, forHost: "irc.example.net")

		#expect(expired.isExpired)
		#expect(policyStore.policy(forHost: "irc.example.net") == nil)
		#expect(policyStore.enforcement(forHost: "irc.example.net") == nil)
	}
}
