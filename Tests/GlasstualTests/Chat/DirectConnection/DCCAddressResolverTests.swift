// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

@MainActor
@Suite("DCC address resolver", .timeLimit(.minutes(1)))
struct DCCAddressResolverTests {
	/// An address service that answers when the test says so.
	private final class Service {
		private(set) var requests: [CheckedContinuation<String?, Never>] = []

		func address() async -> String? {
			await withCheckedContinuation { requests.append($0) }
		}
	}

	private func resolver(
		_ method: FileTransferIPAddressSource, manual: String? = nil,
		source: @escaping @MainActor () async -> String? = { nil }
	) -> DCCAddressResolver {
		DCCAddressResolver(settings: { .init(method: method, manualAddress: manual) }, source: source)
	}

	@Test("Two offers made at once share one lookup, and its answer is remembered")
	func sharedLookup() async throws {
		let service = Service()
		let resolver = resolver(.routerThenIpify, source: service.address)
		let first = Task { await resolver.address() }
		let second = Task { await resolver.address() }
		try await Eventually.until("the lookup") { service.requests.isEmpty == false }

		service.requests[0].resume(returning: "93.184.216.34")

		#expect(await first.value == "93.184.216.34")
		#expect(await second.value == "93.184.216.34")
		#expect(await resolver.address() == "93.184.216.34")
		#expect(service.requests.count == 1)
	}

	@Test("Whoever is waiting when the network or the settings change is answered anew")
	func invalidatedLookup() async throws {
		let service = Service()
		let resolver = resolver(.routerThenIpify, source: service.address)
		let waiting = Task { await resolver.address() }
		try await Eventually.until("the first lookup") { service.requests.count == 1 }

		resolver.invalidate()
		service.requests[0].resume(returning: "93.184.216.34")
		try await Eventually.until("the second lookup") { service.requests.count == 2 }
		service.requests[1].resume(returning: "93.184.216.35")

		#expect(await waiting.value == "93.184.216.35")
	}

	@Test("An entered address wins over the router's, and one that is no address is none")
	func manualAddress() async {
		#expect(await resolver(.manual, manual: "192.168.1.4").address(routerAddress: "93.184.216.34") == "192.168.1.4")
		#expect(await resolver(.manual, manual: "192.168.1").address(routerAddress: "93.184.216.34") == nil)
		#expect(await resolver(.manual).address(routerAddress: "93.184.216.34") == nil)
	}

	@Test("With only the router to ask there is no address unless it mapped a port")
	func routerOnly() async {
		let resolver = resolver(.routerOnly, source: { "93.184.216.35" })

		#expect(await resolver.address() == nil)
		#expect(await resolver.address(routerAddress: "10.0.0.1") == nil)
		#expect(await resolver.address(routerAddress: "93.184.216.34") == "93.184.216.34")
	}

	@Test("The stored values of the address sources are fixed")
	func storedValues() {
		#expect(FileTransferIPAddressSource.routerOnly.rawValue == 0)
		#expect(FileTransferIPAddressSource.routerThenIpify.rawValue == 1)
		#expect(FileTransferIPAddressSource.routerThenRandomService.rawValue == 2)
		#expect(FileTransferIPAddressSource.manual.rawValue == 3)
	}
}
