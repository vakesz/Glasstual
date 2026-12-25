// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

@testable import Glasstual
import Testing

/// The IPv6 ranges that are not the internet, or that lead to an IPv4 address
/// written inside them. `DCCWireFormatTests` covers the plain addresses.
@Suite("Public address policy")
struct PublicAddressPolicyTests {
	@Test("An address in the assigned IPv6 range is on the internet", arguments: [
		"2606:4700:4700::1111", "2001:4860:4860::8888", "2a00:1450::1", "2001:200::1", "3fff:1000::1",
	])
	func assignedRangeIsRoutable(_ address: String) {
		#expect(PublicAddressPolicy.scope(of: address) == .routable)
	}

	@Test("A 6to4 address leads where the IPv4 address inside it leads", arguments: [
		("2002:5db8:d822::1", PublicAddressPolicy.AddressScope.routable),
		("2002:7f00:1::1", .unusable),
		("2002:a9fe:a9fe::1", .unusable),
		("2002:a00:1::1", .privateNetwork),
		("2002:c0a8:101::1", .privateNetwork),
	])
	func sixToFourFollowsItsIPv4Address(_ address: String, scope: PublicAddressPolicy.AddressScope) {
		#expect(PublicAddressPolicy.scope(of: address) == scope)
	}

	@Test("A tunnel, translation or reserved range is never dialled", arguments: [
		// Teredo and the other IETF protocol assignments.
		"2001:0:7f00:1::1", "2001::1", "2001:2::1", "2001:1ff::1",
		// NAT64 for one network, and the translated form of an IPv4 address.
		"64:ff9b:1::7f00:1", "64:ff9b:1::808:808", "::ffff:0:127.0.0.1", "::ffff:0:10.0.0.1",
		// Site-local, discard-only, documentation and unassigned.
		"fec0::1", "feff::1", "100::1", "2001:db8::1", "3fff::1", "3fff:fff::1", "4000::1", "5f00::1", "e000::1",
	])
	func reservedRangesAreUnusable(_ address: String) {
		#expect(PublicAddressPolicy.scope(of: address) == .unusable)
	}
}
