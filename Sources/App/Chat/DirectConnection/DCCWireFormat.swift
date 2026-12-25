// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation

/// The DCC CTCP wire spellings: how a filename is quoted in an offer, how an
/// address is written into one and read back out, and which peer-supplied
/// addresses the session is willing to dial, by ``PublicAddressPolicy``.
///
/// Pure transformations over text, so an offer round-trips deterministically
/// and is testable without a socket.
nonisolated enum DCCWireFormat {
	/// `filename` as an offer writes it: sanitised, and quoted when it holds a
	/// space, because the offer is a space-separated CTCP payload.
	static func escapedFilename(_ filename: String) -> String {
		var escaped = filename.safeFilename

		guard escaped.contains(" ") else {
			return escaped
		}

		escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")

		return "\"\(escaped)\""
	}

	/// `address` as an offer carries it: IPv4 packed into its decimal integer,
	/// IPv6 left as written, and `nil` when it is neither.
	static func wireAddress(_ address: String) -> String? {
		if address.isIPv6Address {
			return address
		}

		guard let octets = ipv4Octets(address) else {
			return nil
		}

		var packed: UInt32 = 0

		for octet in octets {
			packed = (packed << 8) | UInt32(octet)
		}

		return String(packed)
	}

	/// The inverse of ``wireAddress(_:)``: a packed IPv4 integer becomes dotted
	/// quads, and anything else is returned as it arrived.
	static func displayAddress(_ address: String) -> String {
		guard address.isEmpty == false,
		      address.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
		      // Anything wider than 32 bits is not a packed IPv4 address, and
		      // saturating it would fabricate one the peer never sent.
		      let packedValue = UInt32(address)
		else {
			return address
		}

		var packed = packedValue
		var octets: [String] = []

		for _ in 0 ..< 4 {
			octets.append(String(packed & 0xFF))
			packed >>= 8
		}

		return octets.reversed().joined(separator: ".")
	}

	/// Whether the session dials the address an offer named. The peer, not the
	/// user, chooses this address, so a private network needs the user's leave.
	static func accepts(_ address: String, allowingPrivateNetworks: Bool) -> Bool {
		switch PublicAddressPolicy.scope(of: address) {
		case .routable: true
		case .privateNetwork: allowingPrivateNetworks
		case .unusable: false
		}
	}

	/** The one address a listener takes a connection from, given the address the
	 peer's offer named, or `""` when anyone may connect.

	 Only an internet address identifies the peer. Reverse offers commonly carry
	 a placeholder such as `199` or `0`, and a peer behind NAT names the private
	 address it knows itself by while its connection arrives from the router's. */
	static func pinnedPeerAddress(offered address: String?) -> String {
		guard let address, PublicAddressPolicy.isDialableAddress(address) else { return "" }

		return address
	}

	// MARK: - Parsing

	private static func ipv4Octets(_ address: String) -> [UInt8]? {
		let components = address.components(separatedBy: ".")

		guard components.count == 4 else {
			return nil
		}

		var octets: [UInt8] = []

		for component in components {
			guard component.isEmpty == false,
			      component.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
			      let value = UInt8(component)
			else {
				return nil
			}

			octets.append(value)
		}

		return octets
	}
}

extension Character {
	/// Wire numbers are ASCII, in every DCC offer. `isNumber` also admits `²`,
	/// `٣` and `½`, which are not digits a peer's client would send.
	nonisolated var isASCIIDigit: Bool { // nonisolated: pure
		isASCII && isNumber
	}
}
