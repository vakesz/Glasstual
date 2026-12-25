// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("Bundled network list", .serialized)
struct NetworkListTests {
	@Test("Every bundled entry parses with a name, an address and a port")
	func bundledListParses() {
		let list = NetworkList()

		#expect(list.listOfNetworks.count > 20)

		for network in list.listOfNetworks {
			#expect(network.networkName.isEmpty == false)
			#expect(network.serverAddress.isEmpty == false, "\(network.networkName) has no address")
			#expect(network.serverPort != 0, "\(network.networkName) has no port")
			#expect(network.suggestedChannels.count <= 3)
			#expect(Set(network.suggestedChannels).count == network.suggestedChannels.count)
			#expect(network.networkDescription.isEmpty == false)
		}
	}

	/// The loader drops an entry it cannot read, so the count is compared with
	/// the property list itself.
	@Test("No entry of the property list is dropped, and no name is used twice")
	func everyRawEntryParses() throws {
		let entries = try #require(BundleResources.array(fromResources: "IRCNetworks", cacheValue: false))
		let networks = NetworkList().listOfNetworks

		#expect(networks.count == entries.count)
		#expect(Set(networks.map { $0.networkName.lowercased() }).count == networks.count)
	}

	@Test("The bundled list is sorted alphabetically, ignoring case")
	func bundledListIsSortedAlphabetically() {
		let list = NetworkList()
		let networks = list.listOfNetworks

		for index in networks.indices.dropFirst() {
			let previous = networks[networks.index(before: index)]
			let current = networks[index]
			let result = previous.networkName.caseInsensitiveCompare(current.networkName)

			#expect(
				result != .orderedDescending,
				"\(previous.networkName) sorts after \(current.networkName)"
			)
		}
	}

	/// A misspelt name in the curated list is dropped silently.
	@Test("Every popular network name is found in the bundled list")
	func everyPopularNameResolves() {
		#expect(NetworkList().popularNetworks.count == NetworkList.popularNetworkNames.count)
	}

	@Test("A network that has shut down or cannot be reached is not offered", arguments: [
		"Chatspike",
		"DareNET",
		"freenode",
		"PonyChat",
		"IdleChat",
		"GeeksIRC",
		"NixtrixIRC",
		"Mozor",
		"Thinkstack",
		"StormBit",
		"Snyde",
		"Mibbit",
		"TWiT",
		"Ewnix",
		"TinyCrab",
	])
	func unavailableNetworksAreGone(_ name: String) {
		#expect(NetworkList().network(named: name) == nil, "\(name) should have been removed")
	}

	@Test("Name and address lookups ignore case")
	func lookupsIgnoreCase() throws {
		let list = NetworkList()
		let libera = try #require(list.network(named: "libera.chat"), "Missing Libera.Chat")

		#expect(list.network(withServerAddress: "IRC.LIBERA.CHAT") == libera)
	}

	@Test("An entry without a server address is not a network")
	func entryWithoutAddressIsRejected() {
		let network = Network(dictionary: ["name": "Nowhere"])

		#expect(network == nil)
	}

	@Test("An entry without a port takes the port its security setting implies")
	func entryDefaultsPortFromSecurity() {
		let secured = Network(dictionary: [
			"name": "A",
			"serverAddress": "a.example",
			"prefersSecuredConnection": true,
		])
		let plain = Network(dictionary: [
			"name": "B",
			"serverAddress": "b.example",
		])

		#expect(secured?.serverPort == 6697)
		#expect(plain?.serverPort == 6667)
		#expect(plain?.networkDescription == "")
		#expect(plain?.suggestedChannels == [])
		#expect(plain?.registrationNote == nil)
	}

	@Test("A registration string maps to its case, and anything else means none", arguments: [
		("required", NetworkRegistration.required),
		("Optional", .optional),
		("none", .none),
		(nil, .none),
		("bogus", .none),
	] as [(String?, NetworkRegistration)])
	func registrationParsing(_ string: String?, _ expected: NetworkRegistration) {
		#expect(NetworkList.registration(from: string) == expected)
	}

	@Test("Services or SASL alone is enough to show the account fields", arguments: [
		(NetworkRegistration.none, false, false),
		(.none, true, true),
		(.optional, false, true),
		(.optional, true, true),
		(.required, false, true),
		(.required, true, true),
	])
	func accountFieldsFollowServicesOrSASL(
		_ registration: NetworkRegistration,
		_ saslSupported: Bool,
		_ isShown: Bool
	) {
		#expect(NetworkList.accountFieldsApply(to: registration, saslSupported: saslSupported) == isShown)
	}
}
