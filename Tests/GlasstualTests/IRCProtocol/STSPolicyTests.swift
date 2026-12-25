// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Testing

@MainActor
@Suite("Strict transport security policy", .serialized)
struct STSPolicyTests {
	/** A nil user defaults store keeps everything in memory. */
	private func makeStore() -> STSPolicyStore {
		STSPolicyStore(stores: nil)
	}

	@Test("An overflowing duration persists the largest finite expiry and still requires TLS")
	func overflowingDurationRemainsEnforced() throws {
		let values = try #require(STSCapabilityValues.values(fromCapabilityValues: [
			"duration=" + String(repeating: "9", count: 400),
		]))
		#expect(values.hasDuration)
		#expect(values.duration == .greatestFiniteMagnitude)

		let suiteName = "STSPolicyTests.\(UUID().uuidString)"
		let userDefaults = try #require(UserDefaults(suiteName: suiteName))
		defer { userDefaults.removePersistentDomain(forName: suiteName) }
		let store = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))
		#expect(store.applyCapabilityValues(
			values, forHost: "irc.example.net", connectedPort: 6697, transport: .irc,
			secured: true, certificateChainValidated: true
		) == .stored(.port(6697)))

		let reloadedStore = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))
		let policy = try #require(reloadedStore.policy(forHost: "irc.example.net"))
		#expect(policy.expiresAt.timeIntervalSince1970.isFinite)
		#expect(policy.expiresAt.timeIntervalSince1970 == .greatestFiniteMagnitude)
		#expect(reloadedStore.enforcement(forHost: "irc.example.net") == .port(6697))
	}

	@Test("A policy written to user defaults is read back by a fresh store")
	func policyPersistsAndReloadsFromUserDefaults() throws {
		let suiteName = "STSPolicyTests.\(UUID().uuidString)"
		let userDefaults = try #require(UserDefaults(suiteName: suiteName))
		defer { userDefaults.removePersistentDomain(forName: suiteName) }

		let store = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))
		let policy = STSPolicy(port: 6697, expiresAt: Date(timeIntervalSinceNow: 300), preload: true)

		store.setPolicy(policy, forHost: "IRC.EXAMPLE.NET")

		let storedDictionary = try #require(userDefaults.dictionary(forKey: SettingsKeys.Connection.stsPolicies.name))

		#expect(storedDictionary["irc.example.net"] != nil)

		let reloadedStore = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))
		let reloadedPolicy = try #require(reloadedStore.policy(forHost: "irc.example.net"))

		#expect(reloadedPolicy.scope == .port(6697))
		#expect(reloadedPolicy.preload)
	}

	@Test("A policy learned over a WebSocket requires TLS without pinning a port")
	func webSocketStoresHostOnlyPolicy() throws {
		let store = makeStore()
		let values = try #require(STSCapabilityValues.values(fromCapabilityValues: ["duration=300"]))

		let action = store.applyCapabilityValues(
			values, forHost: "irc.example.net", connectedPort: 443, transport: .webSocket,
			secured: true, certificateChainValidated: true
		)

		#expect(action == .stored(.host))
		#expect(store.enforcement(forHost: "irc.example.net") == .host)
	}

	@Test("A WebSocket offer renews an existing port pin and keeps its port; an IRC offer replaces it")
	func webSocketKeepsExistingPortPin() throws {
		let store = makeStore()
		store.setPolicy(STSPolicy(port: 6697, expiresAt: Date(timeIntervalSinceNow: 60), preload: false), forHost: "irc.example.net")
		let values = try #require(STSCapabilityValues.values(fromCapabilityValues: ["duration=300", "preload"]))

		let action = store.applyCapabilityValues(
			values, forHost: "irc.example.net", connectedPort: 443, transport: .webSocket,
			secured: true, certificateChainValidated: true
		)

		#expect(action == .stored(.port(6697)))
		let renewed = try #require(store.policy(forHost: "irc.example.net"))
		#expect(renewed.scope == .port(6697))
		#expect(renewed.preload)
		#expect(renewed.expiresAt > Date(timeIntervalSinceNow: 200))

		store.setPolicy(STSPolicy(scope: .host, expiresAt: .distantFuture, preload: false), forHost: "irc.example.net")
		#expect(store.applyCapabilityValues(
			values, forHost: "irc.example.net", connectedPort: 7000, transport: .irc,
			secured: true, certificateChainValidated: true
		) == .stored(.port(7000)))
		#expect(store.enforcement(forHost: "irc.example.net") == .port(7000))
	}

	@Test("A host-only policy is read back by a fresh store")
	func hostOnlyPolicyPersists() throws {
		let suiteName = "STSPolicyTests.\(UUID().uuidString)"
		let userDefaults = try #require(UserDefaults(suiteName: suiteName))
		defer { userDefaults.removePersistentDomain(forName: suiteName) }
		STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName)).setPolicy(
			STSPolicy(scope: .host, expiresAt: Date(timeIntervalSinceNow: 300), preload: true),
			forHost: "irc.example.net"
		)

		let reloaded = try #require(STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))
			.policy(forHost: "irc.example.net"))

		#expect(reloaded.scope == .host)
		#expect(reloaded.preload)
		let stored = try #require(userDefaults.dictionary(forKey: SettingsKeys.Connection.stsPolicies.name))
		let entry = try #require(stored["irc.example.net"] as? [String: Any])
		#expect(entry["port"] == nil)
	}

	@Test("A policy stored before host-only scopes reads back as pinned to its port")
	func legacyPolicyReadsAsPortPin() throws {
		let suiteName = "STSPolicyTests.\(UUID().uuidString)"
		let userDefaults = try #require(UserDefaults(suiteName: suiteName))
		defer { userDefaults.removePersistentDomain(forName: suiteName) }
		userDefaults.set([
			"irc.example.net": [
				"port": 6697,
				"expiresAt": Date(timeIntervalSinceNow: 300).timeIntervalSince1970,
				"preload": false,
			],
		], forKey: SettingsKeys.Connection.stsPolicies.name)

		let store = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))

		#expect(store.enforcement(forHost: "irc.example.net") == .port(6697))
	}

	@Test("A stored port policy has exactly the keys and values the format defines")
	func storedPortPolicyShape() {
		let policy = STSPolicy(port: 6697, expiresAt: Date(timeIntervalSince1970: 1_900_000_000.5), preload: true)

		#expect(PropertyListModel.encode(policy) == [
			"port": .integer(6697), "expiresAt": .double(1_900_000_000.5), "preload": .boolean(true),
		])
		#expect(PropertyListModel.encode(STSPolicy(scope: .host, expiresAt: policy.expiresAt, preload: false)) == [
			"scope": .string("host"), "expiresAt": .double(1_900_000_000.5), "preload": .boolean(false),
		])
	}

	@Test("An unusable stored entry costs only itself, and a whole-second expiry loads")
	func malformedEntriesAreSkipped() throws {
		let suiteName = "STSPolicyTests.\(UUID().uuidString)"
		let userDefaults = try #require(UserDefaults(suiteName: suiteName))
		defer { userDefaults.removePersistentDomain(forName: suiteName) }
		let expiry = Int(Date(timeIntervalSinceNow: 300).timeIntervalSince1970)
		userDefaults.set([
			"zero.example.net": ["port": 0, "expiresAt": expiry],
			"large.example.net": ["port": 70000, "expiresAt": expiry],
			"undated.example.net": ["port": 6697],
			"valid.example.net": ["port": 6697, "expiresAt": expiry],
		], forKey: SettingsKeys.Connection.stsPolicies.name)

		let store = STSPolicyStore(stores: SettingsStores(suite: userDefaults, named: suiteName))

		#expect(store.enforcement(forHost: "zero.example.net") == nil)
		#expect(store.enforcement(forHost: "large.example.net") == nil)
		#expect(store.enforcement(forHost: "undated.example.net") == nil)
		#expect(store.enforcement(forHost: "valid.example.net") == .port(6697))
		#expect(store.policy(forHost: "valid.example.net")?.preload == false)
	}

	@Test("Only ASCII digits make a port")
	func portDigitsAreASCII() throws {
		let values = try #require(STSCapabilityValues.values(fromCapabilityValues: ["port=\u{0666}\u{0666}"]))

		#expect(values.port == 0)
	}

	/** A policy is about a name, not a spelling of it. `irc.example.com.` is the
	 root-anchored form of `irc.example.com`, a bracketed IPv6 literal is the
	 same host as a bare one, and DNS names are case-insensitive. Keying on the
	 text as typed filed those as separate hosts, so a policy stored under the
	 spelling one connection used never applied to the next. */
	@Test(arguments: [
		("irc.example.com.", "irc.example.com"),
		("irc.example.com", "irc.example.com."),
		("IRC.Example.COM", "irc.example.com"),
		("irc.example.com..", "IRC.EXAMPLE.COM."),
		("[2001:db8::1]", "2001:db8::1"),
	])
	func spellingsOfTheSameHostShareOnePolicy(_ stored: String, _ looked: String) {
		let store = makeStore()
		store.setPolicy(STSPolicy(port: 6697, expiresAt: .distantFuture, preload: false), forHost: stored)

		#expect(store.policy(forHost: looked) != nil)
	}

	/// Normalising has to stop at the host: two different names still get two
	/// different policies.
	@Test("Different hosts keep different policies")
	func differentHostsAreNotMerged() {
		let store = makeStore()
		store.setPolicy(STSPolicy(port: 6697, expiresAt: .distantFuture, preload: false), forHost: "irc.example.com")

		#expect(store.policy(forHost: "irc.example.net") == nil)
		#expect(store.policy(forHost: "other.irc.example.com") == nil)
	}

	/// Removing has to normalise the same way, or a policy the user cleared
	/// under one spelling stays in force under another.
	@Test("A policy is removed whichever spelling names it")
	func removalNormalisesTheSameWay() {
		let store = makeStore()
		store.setPolicy(STSPolicy(port: 6697, expiresAt: .distantFuture, preload: false), forHost: "irc.example.com")

		store.removePolicy(forHost: "IRC.example.com.")

		#expect(store.policy(forHost: "irc.example.com") == nil)
	}
}

/** `sts.performedUpgrade` stops one connection attempt from upgrading twice.

 It was cleared only by a successful TLS handshake, so an upgrade that failed to
 connect left it set for the life of the session object and every later STS offer
 from that server was ignored — the session kept talking in the clear to a server
 that had asked it not to. The session the flag guards ends at the disconnect. */
@MainActor
@Suite("STS upgrade state")
struct ConnectionSTSUpgradeResetTests {
	@Test("A disconnect clears the upgrade flag")
	func disconnectClearsTheUpgradeFlag() {
		let session = TestServerSession(configDictionary: ["nickname": "mara"])
		defer { session.stopAllTimers() }
		_ = session.sts.beginUpgrade(to: PendingIRCEndpoint(
			host: "irc.example.net", port: 6697, secured: true, origin: nil, reason: .stsUpgrade
		))
		#expect(session.sts.performedUpgrade)

		session.resetAllPropertyValues()

		#expect(session.sts.performedUpgrade == false)
	}
}
