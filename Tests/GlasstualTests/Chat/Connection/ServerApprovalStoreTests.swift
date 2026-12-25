// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Server approvals")
struct ServerApprovalStoreTests {
	private static let fingerprint = Data(repeating: 0xA5, count: 32)

	/// Settings of the test's own, removed when it ends.
	private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
		let suite = "com.vakesz.glasstual.tests.approvals.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		try body(defaults)
	}

	@Test("Approvals survive a relaunch, each for its own server and port")
	func approvalsAreStored() throws {
		try withDefaults { defaults in
			let store = ServerApprovalStore(userDefaults: defaults)
			store.rememberCertificate(fingerprint: Self.fingerprint, forHost: "irc.example.org", port: 6697)
			store.allowLegacyCipherSuites(forHost: "irc.example.org", port: 6697)
			store.allowLegacyCipherSuites(forHost: "2001:db8::1", port: 7000)

			let reloaded = ServerApprovalStore(userDefaults: defaults)

			#expect(reloaded.approval(forHost: "irc.example.org", port: 6697)
				== ServerApproval(certificateFingerprint: Self.fingerprint, allowsLegacyCipherSuites: true))
			#expect(reloaded.approval(forHost: "[2001:db8::1]", port: 7000)
				== ServerApproval(certificateFingerprint: nil, allowsLegacyCipherSuites: true))
			#expect(reloaded.approval(forHost: "irc.example.org", port: 6698) == nil)
			#expect(reloaded.approval(forHost: "example.org", port: 6697) == nil)
		}
	}

	@Test("The stored form is keyed by server and port")
	func storedForm() throws {
		try withDefaults { defaults in
			let store = ServerApprovalStore(userDefaults: defaults)
			store.rememberCertificate(fingerprint: Self.fingerprint, forHost: "IRC.Example.org.", port: 6697)

			let stored = try #require(defaults.dictionary(forKey: SettingsKeys.Connection.serverApprovals.name))
			let entry = try #require(stored["irc.example.org:6697"] as? [String: Any])

			#expect(stored.count == 1)
			#expect(entry["certificateSHA256"] as? Data == Self.fingerprint)
			#expect(entry["allowsLegacyCipherSuites"] == nil)
		}
	}

	@Test(
		"A server is found however its name is spelled",
		arguments: ["irc.example.org", "IRC.EXAMPLE.ORG", "irc.example.org."]
	)
	func spellingMakesNoDifference(spelling: String) {
		let store = ServerApprovalStore(userDefaults: nil)
		store.rememberCertificate(fingerprint: Self.fingerprint, forHost: spelling, port: 6697)

		#expect(store.approval(forHost: "irc.example.org", port: 6697)?.certificateFingerprint == Self.fingerprint)
	}

	@Test("Accepting another certificate replaces the first and keeps the rest")
	func anotherCertificateReplacesTheFirst() {
		let store = ServerApprovalStore(userDefaults: nil)
		let other = Data(repeating: 0x5A, count: 32)
		store.allowLegacyCipherSuites(forHost: "irc.example.org", port: 6697)
		store.rememberCertificate(fingerprint: Self.fingerprint, forHost: "irc.example.org", port: 6697)
		store.rememberCertificate(fingerprint: other, forHost: "irc.example.org", port: 6697)

		#expect(store.approval(forHost: "irc.example.org", port: 6697)
			== ServerApproval(certificateFingerprint: other, allowsLegacyCipherSuites: true))
	}

	@Test("A forgotten server stays forgotten")
	func forgettingIsStored() throws {
		try withDefaults { defaults in
			let store = ServerApprovalStore(userDefaults: defaults)
			store.rememberCertificate(fingerprint: Self.fingerprint, forHost: "irc.example.org", port: 6697)
			store.forget(host: "irc.example.org", port: 6697)

			#expect(store.approval(forHost: "irc.example.org", port: 6697) == nil)
			#expect(ServerApprovalStore(userDefaults: defaults).approval(forHost: "irc.example.org", port: 6697) == nil)
		}
	}

	@Test("An entry that does not read back whole approves nothing")
	func malformedEntriesAreIgnored() throws {
		try withDefaults { defaults in
			defaults.set([
				"short.example.org:6697": ["certificateSHA256": Data(repeating: 1, count: 20), "allowsLegacyCipherSuites": true],
				"text.example.org:6697": ["certificateSHA256": "abcdef"],
				"number.example.org:6697": ["allowsLegacyCipherSuites": "yes"],
				"empty.example.org:6697": [String: Any](),
				"list.example.org:6697": ["allowsLegacyCipherSuites"],
				"good.example.org:6697": ["allowsLegacyCipherSuites": true],
			] as [String: Any], forKey: SettingsKeys.Connection.serverApprovals.name)
			let store = ServerApprovalStore(userDefaults: defaults)

			for name in ["short", "text", "number", "empty", "list"] {
				#expect(store.approval(forHost: "\(name).example.org", port: 6697) == nil, "\(name)")
			}
			#expect(store.approval(forHost: "good.example.org", port: 6697)?.allowsLegacyCipherSuites == true)
		}
	}

	@Test("Approvals never travel in a settings file")
	func approvalsAreExcludedFromExport() {
		let key = SettingsKeys.Connection.serverApprovals

		#expect(key.traits.contains(.excludedFromExport))
		#expect(SettingsKeys.Connection.all.contains { $0.name == key.name })
	}

	@Test("Server Properties lists each approved address of the network once")
	func listedApprovals() {
		let store = ServerApprovalStore(userDefaults: nil)
		store.allowLegacyCipherSuites(forHost: "one.example.org", port: 6697)
		store.allowLegacyCipherSuites(forHost: "elsewhere.example.org", port: 6697)
		let servers = ["one.example.org", "two.example.org", "ONE.example.org"].map {
			ServerEndpoint(serverAddress: $0, serverPort: 6697, prefersSecuredConnection: true)
		}

		let entries = ServerApprovalsSection.entries(for: servers, in: store)

		#expect(entries.map(\.id) == ["one.example.org:6697"])
	}
}
