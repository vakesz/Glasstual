// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import os

/** Makes a listening port reachable from outside, and works out the port and
 address an offer should name for it.

 A port the router would not map may still be reachable, directly or because the
 user forwarded it, so the listener is offered either way. The router keeps the
 mapping until ``close()``. */
@MainActor
final class DCCPortAdvertisement {
	/// What a router answered when asked to map the port.
	nonisolated struct Mapping: Sendable {
		var error: Int32
		/// Whether the router's address is another than this Mac's own.
		var isMapped: Bool
		var publicPort: UInt16
		var publicAddress: String?
	}

	/// The port listened on here, whichever one the router made public.
	let port: UInt16
	private let addresses: DCCAddressResolver
	private let mapper: PortMapper
	private let notifications = NotificationSubscriptions()
	/// Ends the wait for the router when the port is given up.
	private var answers: AsyncStream<Void>.Continuation?

	init(port: UInt16, addresses: DCCAddressResolver) {
		self.port = port
		self.addresses = addresses
		mapper = PortMapper(port: port)
		mapper.mapTCP = true
		mapper.mapUDP = false
		mapper.desiredPublicPort = port
	}

	isolated deinit {
		close()
	}

	/// The port and address to offer, or `nil` when no address could be found
	/// or the port was closed meanwhile. To be asked once.
	func endpoint() async -> (port: UInt16, address: String)? {
		guard Task.isCancelled == false else { return nil }
		let mapping = await mapPort()
		guard Task.isCancelled == false else { return nil }
		let offered = Self.offered(for: mapping, listeningOn: port)
		if offered.routerAddress == nil {
			DirectConnectionLog.transport.error(
				"The router did not make the port public: error \(mapping.error, privacy: .public)"
			)
		} else {
			DirectConnectionLog.transport.info("Mapped DCC port \(offered.port, privacy: .public)")
		}
		return await addresses.address(routerAddress: offered.routerAddress).map { (offered.port, $0) }
	}

	/// Gives the mapping back to the router.
	func close() {
		notifications.cancelAll()
		answers?.finish()
		answers = nil
		mapper.close()
	}

	/** What to offer given the router's answer.

	 A router behind another one maps a port on an address the internet cannot
	 reach, a private or carrier-grade NAT one. Its public port means nothing
	 then, so the offer names the local port, which the user may have forwarded,
	 and the address is found another way. */
	static func offered(for mapping: Mapping, listeningOn port: UInt16) -> (port: UInt16, routerAddress: String?) {
		guard mapping.error == 0, mapping.isMapped, mapping.publicPort != 0,
		      let address = mapping.publicAddress, PublicAddressPolicy.isDialableAddress(address)
		else { return (port, nil) }
		return (mapping.publicPort, address)
	}

	/// Waits for the router's first answer. The mapping is renewed for as long
	/// as it is held, and each renewal answers again.
	private func mapPort() async -> Mapping {
		let (replies, continuation) = AsyncStream<Void>.makeStream()
		answers = continuation
		notifications.observe(.portMapperDidChange, object: mapper) { _ in
			continuation.yield()
		}
		if mapper.open() {
			for await _ in replies {
				break
			}
		}
		notifications.cancelAll()
		return Mapping(
			error: mapper.error,
			isMapped: mapper.isMapped,
			publicPort: mapper.publicPort,
			publicAddress: mapper.publicAddress
		)
	}
}
