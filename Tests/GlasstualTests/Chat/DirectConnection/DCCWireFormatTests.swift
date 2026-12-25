// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
struct DCCWireFormatTests {
	/// A digit string wider than 32 bits is not a packed IPv4 address, so it is
	/// left as it arrived rather than clamped or cut to one.
	@Test(arguments: ["4294967296", "99999999999999999999", "18446744073709551616"])
	func addressesWiderThanThirtyTwoBitsAreNotTurnedIntoIPv4(_ address: String) {
		#expect(DCCWireFormat.displayAddress(address) == address)
	}

	@Test
	func packedAddressesStillRoundTrip() {
		#expect(DCCWireFormat.displayAddress("3232235786") == "192.168.1.10")
		#expect(DCCWireFormat.displayAddress("4294967295") == "255.255.255.255")
		#expect(DCCWireFormat.wireAddress("192.168.1.10") == "3232235786")
		#expect(DCCWireFormat.wireAddress("255.255.255.255") == "4294967295")
	}

	/// An out-of-range octet would corrupt its neighbours when packed.
	@Test(arguments: ["192.168.1.256", "192.168.1.-1", "999.1.1.1", "1.2.3", "1.2.3.4.5", "a.b.c.d", "1..2.3"])
	func outOfRangeOctetsAreRejected(_ address: String) {
		#expect(DCCWireFormat.wireAddress(address) == nil)
	}

	// MARK: - Which addresses are dialled

	@Test("An internet address is dialled whatever the setting", arguments: [
		"93.184.216.34", "8.8.8.8", "172.32.0.1", "2606:4700::1111",
		// The neighbours of the reserved ranges.
		"192.0.3.1", "198.20.0.1", "198.51.101.1", "203.0.114.1",
		// A mapped address whose embedded IPv4 half is routable.
		"::ffff:8.8.8.8",
	])
	func routableAddresses(_ address: String) {
		#expect(PublicAddressPolicy.scope(of: address) == .routable)
		#expect(PublicAddressPolicy.isDialableAddress(address))
		#expect(DCCWireFormat.accepts(address, allowingPrivateNetworks: false))
	}

	@Test("A private network or VPN address is dialled only when the user allows it", arguments: [
		"10.1.2.3", "192.168.0.5", "172.16.0.1", "172.31.255.254", "100.64.0.1", "100.127.255.254",
		"fd00::1", "fc00::1",
		// The same addresses in their IPv6 spellings.
		"::ffff:10.0.0.1", "::ffff:192.168.1.1", "64:ff9b::a00:1",
	])
	func privateAddresses(_ address: String) {
		#expect(PublicAddressPolicy.scope(of: address) == .privateNetwork)
		#expect(PublicAddressPolicy.isDialableAddress(address) == false)
		#expect(DCCWireFormat.accepts(address, allowingPrivateNetworks: false) == false)
		#expect(DCCWireFormat.accepts(address, allowingPrivateNetworks: true))
	}

	@Test("Any other address is never dialled", arguments: [
		"127.0.0.1", "169.254.1.1", "0.0.0.0", "0.0.0.199", "224.0.0.1", "255.255.255.255",
		"::1", "::", "fe80::1", "ff02::1", "not-an-address", "",
		// IPv6 spellings of a refused IPv4 address: mapped, the deprecated
		// compatible form, and NAT64.
		"::ffff:127.0.0.1", "::FFFF:169.254.1.1", "::127.0.0.1", "64:ff9b::7f00:1",
		// Loopback and unspecified, written out in full.
		"0:0:0:0:0:0:0:1", "0000:0000:0000:0000:0000:0000:0000:0001", "0:0:0:0:0:0:0:0",
		// The documentation and benchmarking ranges route nowhere.
		"192.0.2.1", "192.0.0.1", "198.18.0.1", "198.19.255.254", "198.51.100.7", "203.0.113.9", "2001:db8::1",
		// `inet_pton` is strict where `inet_aton` is not: an octal, short or
		// zone-suffixed spelling is not an address a peer gets to name.
		"0177.0.0.1", "127.1", "2130706433", "fe80::1%en0", "1.2.3.4.5",
	])
	func unusableAddresses(_ address: String) {
		#expect(PublicAddressPolicy.scope(of: address) == .unusable)
		#expect(DCCWireFormat.accepts(address, allowingPrivateNetworks: true) == false)
	}

	/// Reverse offers carry a placeholder, or the private address a peer behind
	/// NAT knows itself by. Its connection arrives from neither.
	@Test("Only an internet address in an offer pins the peer", arguments: [
		("0.0.0.199", ""), ("0.0.0.0", ""), ("192.168.1.4", ""), ("", ""), (nil, ""),
		("93.184.216.34", "93.184.216.34"),
	])
	func pinnedPeerAddress(offered: String?, pinned: String) {
		#expect(DCCWireFormat.pinnedPeerAddress(offered: offered) == pinned)
	}

	/** One address has many spellings: `2001:0db8::1` and `2001:db8::1` are the
	 same host, and `Network` reports what it resolved rather than what the offer
	 wrote. The bytes are what a comparison has to be made on. */
	@Test("Two spellings of one address reduce to the same bytes")
	func addressSpellingsReduceToTheSameBytes() throws {
		let padded = try #require(PublicAddressPolicy.addressBytes(of: "2001:0db8:0000::0001"))
		let compact = try #require(PublicAddressPolicy.addressBytes(of: "2001:db8::1"))

		#expect(padded == compact)
		#expect(PublicAddressPolicy.addressBytes(of: "203.0.113.9")?.count == 4)
		#expect(compact.count == 16)
		// Neither family's bytes can collide with the other's: the counts differ.
		#expect(PublicAddressPolicy.addressBytes(of: "203.0.113.9") != compact)
	}

	/// A cloak or a resolved name is not an address, so there is nothing to
	/// canonicalise and the caller is left comparing the text it was given.
	@Test(arguments: ["user/cloak", "host.example.net", ""])
	func nonAddressesHaveNoBytes(_ text: String) {
		#expect(PublicAddressPolicy.addressBytes(of: text) == nil)
	}

	/// An IPv6 address is written into an offer as it stands: only IPv4 is
	/// packed into an integer, so the round trip has to leave IPv6 alone.
	@Test
	func ipv6AddressesPassThroughBothDirections() {
		#expect(DCCWireFormat.wireAddress("2001:db8::1") == "2001:db8::1")
		#expect(DCCWireFormat.displayAddress("2001:db8::1") == "2001:db8::1")
	}

	/// The offer is a space-separated CTCP payload, so a filename holding a
	/// space is quoted and an embedded quote escaped.
	@Test
	func filenamesAreQuotedAndEscapedForTheWire() {
		#expect(DCCWireFormat.escapedFilename("report.txt") == "report.txt")
		#expect(DCCWireFormat.escapedFilename("a/b file.txt") == "\"a_b file.txt\"")
		#expect(DCCWireFormat.escapedFilename("say \"hi\".txt") == "\"say \\\"hi\\\".txt\"")
	}
}
