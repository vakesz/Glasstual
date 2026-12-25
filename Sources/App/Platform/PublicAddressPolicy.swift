// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation

/// Which literal addresses lead to the public internet. An address chosen by
/// someone else, a DCC peer or the author of an image link, is checked here
/// before anything connects to it.
nonisolated enum PublicAddressPolicy {
	/// Where an address someone else supplied leads.
	enum AddressScope {
		/// Anywhere on the internet.
		case routable
		/// A private network or a VPN: reachable from this Mac only when it is
		/// on that network too.
		case privateNetwork
		/// This Mac itself, one link, a reserved range, or no address at all.
		case unusable
	}

	/// Where `address` leads.
	///
	/// Both families are parsed into their address bytes and classified from
	/// them, because one address has many spellings: `::ffff:127.0.0.1` and
	/// `64:ff9b::7f00:1` both dial loopback, and `0:0:0:0:0:0:0:1` is `::1`
	/// written out in full.
	static func scope(of address: String) -> AddressScope {
		if let octets = ipv4Bytes(address) {
			return ipv4Scope(octets)
		}

		guard let bytes = ipv6Bytes(address) else {
			return .unusable
		}

		return ipv6Scope(bytes)
	}

	/// `true` when `address` is on the internet, rather than on this Mac, its
	/// link or a private network.
	static func isDialableAddress(_ address: String) -> Bool {
		scope(of: address) == .routable
	}

	/** `address` as the bytes it names, whichever family it is written in, or
	 `nil` when it is not a literal address at all.

	 Two spellings of one address are one address: `2001:0db8::1` and
	 `2001:db8::1` differ only in how they are written, so addresses are
	 compared by their bytes. */
	static func addressBytes(of address: String) -> [UInt8]? {
		ipv4Bytes(address) ?? ipv6Bytes(address)
	}

	// MARK: - Classification

	private static func ipv4Scope(_ octets: [UInt8]) -> AddressScope {
		switch (octets[0], octets[1], octets[2]) {
		// RFC 1918, and 100.64.0.0/10, which carriers and overlay networks use.
		case (10, _, _), (172, 16 ... 31, _), (192, 168, _), (100, 64 ... 127, _):
			.privateNetwork
		// This network, loopback and link-local.
		case (0, _, _), (127, _, _), (169, 254, _):
			.unusable
		// 192.0.0.0/24 IETF protocol assignments and 192.0.2.0/24 TEST-NET-1.
		case (192, 0, 0), (192, 0, 2):
			.unusable
		// 198.18.0.0/15 benchmarking, and 198.51.100.0/24 TEST-NET-2.
		case (198, 18 ... 19, _), (198, 51, 100):
			.unusable
		// 203.0.113.0/24 TEST-NET-3.
		case (203, 0, 113):
			.unusable
		// Multicast, reserved and broadcast.
		case (224 ... 255, _, _):
			.unusable
		default:
			.routable
		}
	}

	/// The IPv6 well-known NAT64 prefix, `64:ff9b::/96`. An address under it
	/// reaches the IPv4 address in its low 32 bits, so that is what decides.
	private static let nat64WellKnownPrefix: [UInt8] = [
		0x00, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0,
	]

	private static func ipv6Scope(_ bytes: [UInt8]) -> AddressScope {
		// Unspecified (::) and loopback (::1), however they were spelled.
		if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes[15] <= 1 {
			return .unusable
		}

		// ::ffff:0:0/96 mapped, ::/96 compatible, and 64:ff9b::/96 NAT64 all
		// carry an IPv4 address in their low 32 bits.
		let highBytes = Array(bytes.prefix(12))
		let isMapped = highBytes.prefix(10).allSatisfy { $0 == 0 } && highBytes[10] == 0xFF && highBytes[11] == 0xFF
		let isCompatible = highBytes.allSatisfy { $0 == 0 }

		if isMapped || isCompatible || highBytes == nat64WellKnownPrefix {
			return ipv4Scope(Array(bytes.suffix(4)))
		}

		// fc00::/7 unique-local.
		if bytes[0] & 0xFE == 0xFC {
			return .privateNetwork
		}

		/* Only 2000::/3 is assigned to the internet. Everything else is refused
		 by not being in it: link-local, multicast, site-local, discard-only,
		 the NAT64 prefix 64:ff9b:1::/48 of one network, and `::ffff:0:a.b.c.d`. */
		guard bytes[0] & 0xE0 == 0x20 else {
			return .unusable
		}

		// 2002::/16, 6to4: the IPv4 address after the prefix is where it leads.
		if bytes.starts(with: [0x20, 0x02]) {
			return ipv4Scope(Array(bytes[2 ..< 6]))
		}

		// 2001::/23, IETF protocol assignments, among them the Teredo tunnels
		// that carry an IPv4 address of their own.
		if bytes.starts(with: [0x20, 0x01]), bytes[2] & 0xFE == 0 {
			return .unusable
		}

		// 2001:db8::/32 and 3fff::/20, the documentation prefixes.
		if bytes.starts(with: [0x20, 0x01, 0x0D, 0xB8]) || bytes.starts(with: [0x3F, 0xFF]) && bytes[2] & 0xF0 == 0 {
			return .unusable
		}

		return .routable
	}

	// MARK: - Parsing

	private static func ipv4Bytes(_ address: String) -> [UInt8]? {
		/* `inet_pton` reads a leading zero as decimal padding, and a resolver
		 that reads it as octal reaches a different host: `0177.0.0.1` is either
		 177.0.0.1 or loopback depending on who parses it. An offer written that
		 way is not one to resolve either way. */
		guard address.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
			$0.count == 1 || $0.hasPrefix("0") == false
		}) else {
			return nil
		}

		return addressBytes(address, family: AF_INET, byteCount: 4)
	}

	private static func ipv6Bytes(_ address: String) -> [UInt8]? {
		addressBytes(address, family: AF_INET6, byteCount: 16)
	}

	/// The address bytes `inet_pton` reads out of `address`, or `nil` when the
	/// text is not an address of that family. `inet_pton` refuses a zone suffix
	/// and any of the loose forms `inet_aton` accepts, which is what makes the
	/// byte classification above exhaustive.
	private static func addressBytes(_ address: String, family: Int32, byteCount: Int) -> [UInt8]? {
		var bytes = [UInt8](repeating: 0, count: byteCount)
		var parsed: Int32 = 0

		bytes.withUnsafeMutableBytes { buffer in
			parsed = inet_pton(family, address, buffer.baseAddress)
		}

		return parsed == 1 ? bytes : nil
	}
}
