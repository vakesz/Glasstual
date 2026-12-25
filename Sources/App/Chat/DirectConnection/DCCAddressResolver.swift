// Copyright (c) 2008 - 2010 Satoshi Nakagawa <psychs AT limechat DOT net>
// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import CocoaExtensions
import Foundation
import Network

/** Works out the address this Mac's DCC offers name.

 File transfers and direct chats share one, so that two offers made at once ask
 the address service once between them. The answer is remembered until the
 settings or the network this Mac is on change. */
@MainActor
final class DCCAddressResolver {
	/// What the user chose about the address.
	struct Settings {
		var method: FileTransferIPAddressSource
		var manualAddress: String?

		static func current() -> Settings {
			Settings(
				method: SettingsKeys.FileTransfers.ipAddressDetectionMethod.value,
				manualAddress: SettingsKeys.FileTransfers.manuallyEnteredIPAddress.storedValue
			)
		}
	}

	private let settings: @MainActor () -> Settings
	private let source: @MainActor () async -> String?
	private var knownAddress: String?
	private var lookup: Task<String?, Never>?
	/// Counts the times the answer was forgotten, so that a caller waiting for
	/// one can tell that it was asked for under circumstances that have changed.
	private var generation = 0
	private var networkChanges: Task<Void, Never>?

	init(
		settings: @escaping @MainActor () -> Settings = Settings.current,
		source: @escaping @MainActor () async -> String? = { await InternetAddressLookup.address() }
	) {
		self.settings = settings
		self.source = source
	}

	isolated deinit {
		lookup?.cancel()
		networkChanges?.cancel()
	}

	/** The address an offer should name, or `nil` when there is none to be had:
	 the user chose to enter one and has not, left it to a router that did not
	 map a port, or the address service did not answer.

	 `routerAddress` is the public address a port mapping reported, if it made
	 one. An address the user entered wins over it. */
	func address(routerAddress: String? = nil) async -> String? {
		while Task.isCancelled == false {
			let settings = settings()
			if settings.method == .manual {
				return settings.manualAddress.flatMap { DCCWireFormat.wireAddress($0) == nil ? nil : $0 }
			}
			if let routerAddress, PublicAddressPolicy.isDialableAddress(routerAddress) {
				remember(routerAddress)
				return routerAddress
			}
			if let knownAddress {
				return knownAddress
			}
			guard settings.method != .routerOnly else { return nil }

			let asked = generation
			let address = await (lookup ?? startLookup()).value
			if asked == generation {
				return address
			}
		}
		return nil
	}

	/// Forgets the address, because what it would be may have changed. Whoever
	/// is waiting for one is answered under the new circumstances.
	func invalidate() {
		generation += 1
		knownAddress = nil
		lookup?.cancel()
		lookup = nil
	}

	private func startLookup() -> Task<String?, Never> {
		let asked = generation
		let lookup = Task { [weak self, source] () -> String? in
			let address = await source()
			guard let self, asked == generation else { return nil }
			self.lookup = nil
			if let address {
				remember(address)
			}
			return address
		}
		self.lookup = lookup
		return lookup
	}

	private func remember(_ address: String) {
		knownAddress = address
		followNetworkChanges()
	}

	// MARK: - Following the network

	/// The parts of a network path that decide what this Mac looks like from
	/// the internet.
	private struct NetworkPathSignature: Equatable {
		let isSatisfied: Bool
		let interfaces: [String]
		let gateways: [NWEndpoint]

		init(_ path: NWPath) {
			isSatisfied = path.status == .satisfied
			interfaces = path.availableInterfaces.map(\.name)
			gateways = path.gateways
		}
	}

	/// Forgets the address when this Mac moves to another network. There is
	/// nothing to forget before the first answer, so that is when it starts. The
	/// monitor's first report is the network as it already was.
	private func followNetworkChanges() {
		guard networkChanges == nil else { return }
		networkChanges = Task { [weak self] in
			var previous: NetworkPathSignature?
			for await path in NWPathMonitor() {
				let signature = NetworkPathSignature(path)
				if let previous, previous != signature {
					self?.invalidate()
				}
				previous = signature
			}
		}
	}
}
