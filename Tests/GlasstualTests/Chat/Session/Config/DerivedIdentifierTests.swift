// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// Conversations, logs, history and keychain items are filed under these
/// identifiers, so a name has to give the same one in every version.
@MainActor
@Suite("Derived identifiers")
struct DerivedIdentifierTests {
	private static let parent = "8B2F4C1A-0000-4000-8000-00000000000A"

	@Test("A bouncer network keeps its stored identifier", arguments: [
		("42", "93A71374-CED7-5364-A8FC-A2A4D01EDA5B"),
		("7", "81D4A843-5298-5DF1-810F-4AD54904F086"),
		("4", "06C8426E-23AC-5BBA-990F-04D19EB49FB1"),
	])
	func bouncerNetwork(network: String, expected: String) {
		#expect(ServerConfig.bouncerNetworkConnectionIdentifier(parent: Self.parent, network: network) == expected)
	}

	@Test("A re-identified configuration keeps its stored identifier")
	func reidentified() {
		var config = ServerConfig(connectionName: "Libera Chat")
		config.uniqueIdentifier = Self.parent

		#expect(
			config.reidentified(derivedFrom: "import").uniqueIdentifier == "DEA7A862-AE11-5F3E-8A14-0295EFF1C8F0"
		)
	}
}
