// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// Whether previews are on, as a test turns them off while a request waits.
@MainActor
private final class PreviewSetting {
	var isOn = true
}

@Suite("Bounded native inline media", .serialized)
@MainActor
struct InlineImageLoaderTests {
	@Test("Unknown and dishonest lengths are bounded by bytes actually streamed", arguments: [nil, "1", "65537"])
	func streamedBodyLimit(contentLength: String?) async throws {
		var headers = ["Content-Type": "image/gif"]
		headers["Content-Length"] = contentLength
		let url = InlineImageTestProtocol.register(.init(
			headers: headers,
			chunk: Data(repeating: 0, count: 16384),
			repetitions: 5
		))
		defer { InlineImageTestProtocol.remove(url) }
		var limits = InlineImageLimits()
		limits.maximumEncodedBytes = 65536
		await #expect(throws: InlineImageError.self) {
			try await InlineImageTransfer.download(
				url,
				limits: limits,
				route: .system,
				protocolClasses: [InlineImageTestProtocol.self]
			)
		}
	}

	@Test("HTTP response and MIME gates reject before decoding", arguments: [403, 200])
	func responseGates(status: Int) async {
		let url = InlineImageTestProtocol.register(.init(
			status: status,
			headers: ["Content-Type": "text/html"],
			chunk: InlineImageSamples.gif(frames: 1)
		))
		defer { InlineImageTestProtocol.remove(url) }
		await #expect(throws: InlineImageError.self) {
			try await InlineImageTransfer.download(
				url,
				limits: .init(),
				route: .system,
				protocolClasses: [InlineImageTestProtocol.self]
			)
		}
	}

	nonisolated static let readerProxy = SessionWebRoute.proxy(.init(kind: .socks5, host: "127.0.0.1", port: 1080))

	/** The reader clicked to load one host. A redirect to a name only the
	 reader's proxy resolves, perhaps on its own network, is not followed;
	 Tor and the system route keep following redirects their checks allow. */
	@Test("On the reader's proxy a redirect to another host is not followed", arguments: [
		(readerProxy, "elsewhere.invalid", false),
		(readerProxy, "inline-image.invalid", true),
		(SessionWebRoute.tor, "elsewhere.invalid", true),
	])
	func proxyRedirectStaysOnTheClickedHost(route: SessionWebRoute, targetHost: String, follows: Bool) async {
		let chunk = InlineImageSamples.gif(frames: 1)
		let target = InlineImageTestProtocol.register(.init(chunk: chunk), host: targetHost)
		let link = InlineImageTestProtocol.register(.init(redirect: target))
		defer {
			InlineImageTestProtocol.remove(target)
			InlineImageTestProtocol.remove(link)
		}

		let result = try? await InlineImageTransfer.download(
			link,
			limits: .init(),
			route: route,
			protocolClasses: [InlineImageTestProtocol.self],
			torPort: { 9050 }
		)

		#expect(InlineImageTestProtocol.startCount(target) == (follows ? 1 : 0))
		#expect(result == (follows ? chunk : nil))
	}

	@Test("A redirect from HTTPS to an unencrypted address is not followed")
	func redirectToUnencryptedAddressIsRefused() async {
		let target = InlineImageTestProtocol.register(.init(chunk: InlineImageSamples.gif(frames: 1)), scheme: "http")
		let link = InlineImageTestProtocol.register(.init(redirect: target))
		defer {
			InlineImageTestProtocol.remove(target)
			InlineImageTestProtocol.remove(link)
		}

		let result = try? await InlineImageTransfer.download(
			link, limits: .init(), route: .system, protocolClasses: [InlineImageTestProtocol.self]
		)

		// The stub ends a refused redirect with an empty body.
		#expect(result?.isEmpty != false)
		#expect(InlineImageTestProtocol.startCount(link) == 1)
		#expect(InlineImageTestProtocol.startCount(target) == 0)
	}

	@Test("A body exactly at the streaming cap is accepted without trusting its length")
	func exactStreamLimit() async throws {
		let chunk = InlineImageSamples.gif(frames: 2)
		let url = InlineImageTestProtocol.register(.init(chunk: chunk))
		defer { InlineImageTestProtocol.remove(url) }
		var limits = InlineImageLimits()
		limits.maximumEncodedBytes = chunk.count
		let result = try await InlineImageTransfer.download(
			url,
			limits: limits,
			route: .system,
			protocolClasses: [InlineImageTestProtocol.self]
		)
		#expect(result == chunk)
	}

	@Test("Schemes other than HTTPS reject synchronously without network work")
	func schemeGate() throws {
		let budget = InlineImageBudget()
		let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		var rejected = 0
		for address in [
			"file:///tmp/image.png", "ftp://example.invalid/image.png", "data:image/gif;base64,AAAA",
			"http://example.invalid/image.png",
		] {
			let url = try #require(URL(string: address))
			let token = loader
				.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") { result in
					if case .failure = result {
						rejected += 1
					}
				}
			#expect(token == nil)
		}
		#expect(rejected == 4)
		#expect(budget.entryCount == 0)
	}

	@Test("Requests past the global and per-view limits wait, and a cancelled one never starts")
	func concurrentAdmission() async throws {
		let url = InlineImageTestProtocol.register(.init(hold: true))
		defer { InlineImageTestProtocol.remove(url) }
		let budget = InlineImageBudget(maximumRequests: 2, maximumViewRequests: 1)
		let first = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		let second = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		var callbacks = 0
		let completion: @MainActor (Result<TranscriptInlineImage, Error>) -> Void = { _ in callbacks += 1 }
		#expect(first.load(
			url: url,
			route: .system,
			viewIdentifier: "one",
			lineNumber: "1",
			linkIdentifier: "a",
			completion: completion
		) != nil)
		#expect(second.load(
			url: url,
			route: .system,
			viewIdentifier: "one",
			lineNumber: "2",
			linkIdentifier: "a",
			completion: completion
		) != nil)
		#expect(second.load(
			url: url,
			route: .system,
			viewIdentifier: "two",
			lineNumber: "1",
			linkIdentifier: "a",
			completion: completion
		) != nil)
		#expect(first.load(
			url: url,
			route: .system,
			viewIdentifier: "three",
			lineNumber: "1",
			linkIdentifier: "a",
			completion: completion
		) != nil)
		#expect(budget.activeCount == 2)
		#expect(budget.waitingCount == 2)
		try await Eventually.until(timeout: .seconds(3), "both admitted downloads to start") {
			InlineImageTestProtocol.startCount(url) == 2
		}
		second.cancelLoads(forView: "one")
		first.cancelLoads(forView: "three")
		#expect(budget.waitingCount == 0)
		first.cancelLoads(forView: "one")
		second.cancelLoads(forView: "two")
		#expect(budget.activeCount == 2) // Cancellation has not released workers' memory yet.
		try await Eventually.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { budget.entryCount == 0 }
		#expect(InlineImageTestProtocol.startCount(url) == 2)
		#expect(callbacks == 0)
	}

	@Test("A request that waited is refused when it is no longer wanted")
	func unwantedRequestIsRefusedWhenItsTurnComes() async throws {
		let held = InlineImageTestProtocol.register(.init(hold: true))
		let waiting = InlineImageTestProtocol.register(.init(chunk: InlineImageSamples.gif(frames: 1)))
		defer {
			InlineImageTestProtocol.remove(held)
			InlineImageTestProtocol.remove(waiting)
		}
		let budget = InlineImageBudget(maximumRequests: 1)
		let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		let setting = PreviewSetting()
		var failure: InlineImageError?
		loader.load(url: held, route: .system, viewIdentifier: "view", lineNumber: "held", linkIdentifier: "link") { _ in }
		loader.load(
			url: waiting, route: .system, viewIdentifier: "view", lineNumber: "waiting", linkIdentifier: "link",
			isStillWanted: { setting.isOn },
			completion: { result in
				if case let .failure(error) = result {
					failure = error as? InlineImageError
				}
			}
		)
		#expect(budget.waitingCount == 1)

		setting.isOn = false
		loader.cancelLoads(forView: "view", lineNumber: "held")

		try await Eventually.until(timeout: .seconds(3), "the waiting request to be refused") { failure == .noLongerWanted }
		#expect(budget.entryCount == 0)
		#expect(InlineImageTestProtocol.started(waiting) == false)
	}

	@Test("Retained previews consume memory and entry slots until the line is released")
	func retainedReservations() async throws {
		let url = InlineImageTestProtocol.register(.init(chunk: InlineImageSamples.gif(frames: 2)))
		defer { InlineImageTestProtocol.remove(url) }
		let budget = InlineImageBudget(maximumEntries: 1)
		let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		var result: Result<TranscriptInlineImage, Error>?
		loader.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") { result = $0 }
		try await Eventually.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { result != nil }
		let image = try #require(result).get()
		#expect(image.imageData == InlineImageSamples.gif(frames: 2))
		#expect(budget.activeCount == 0)
		#expect(budget.entryCount == 1)
		#expect(budget.reservedByteCount > image.imageData.count)
		var otherDelivered = false
		#expect(loader.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "other", linkIdentifier: "link") {
			if case .success = $0 {
				otherDelivered = true
			}
		} != nil)
		#expect(budget.waitingCount == 1)
		loader.cancelLoads(forView: "view", lineNumber: "line")
		#expect(budget.waitingCount == 0)
		try await Eventually.until(timeout: .seconds(3), "the request that waited to be delivered") { otherDelivered }
		loader.cancelLoads(forView: "view", lineNumber: "other")
		#expect(budget.entryCount == 0)
		#expect(budget.reservedByteCount == 0)
	}

	@Test("A receiver can reject a completed preview and release its reservation synchronously")
	func receiverRejection() async throws {
		let url = InlineImageTestProtocol.register(.init(chunk: InlineImageSamples.gif(frames: 1)))
		defer { InlineImageTestProtocol.remove(url) }
		let budget = InlineImageBudget()
		let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		var delivered = false
		var token: UUID?
		token = loader.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") { result in
			if case .success = result {
				delivered = true
			}
			if let token {
				loader.cancelLoad(token)
			}
			#expect(budget.entryCount == 0)
		}
		try await Eventually.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { delivered }
		#expect(budget.reservedByteCount == 0)
	}

	@Test("Cancellation stops transport, suppresses stale delivery and cannot remove a replacement")
	func cancellationAndReplacement() async throws {
		let pending = InlineImageTestProtocol.register(.init(hold: true))
		let ready = InlineImageTestProtocol.register(.init(chunk: InlineImageSamples.gif(frames: 2)))
		defer {
			InlineImageTestProtocol.remove(pending)
			InlineImageTestProtocol.remove(ready)
		}
		let budget = InlineImageBudget()
		let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
		var stale = 0
		var delivered = 0
		loader
			.load(url: pending, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") { _ in stale += 1 }
		try await Eventually
			.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { InlineImageTestProtocol.started(pending) }
		loader.cancelLoads(forView: "view", lineNumber: "line")
		#expect(loader.load(url: ready, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") {
			if case .success = $0 {
				delivered += 1
			}
		} != nil)
		try await Eventually
			.until(timeout: .seconds(3), "the inline image loader to reach the expected state") {
				delivered == 1 && budget.activeCount == 0 && InlineImageTestProtocol.stopped(pending)
			}
		#expect(stale == 0)
		#expect(budget.entryCount == 1)
		loader.cancelLoads(forView: "view")
		#expect(budget.entryCount == 0)
	}

	@Test("Loader destruction cancels workers without retaining the loader or delivering callbacks")
	func destruction() async throws {
		let url = InlineImageTestProtocol.register(.init(hold: true))
		defer { InlineImageTestProtocol.remove(url) }
		let budget = InlineImageBudget()
		var loader: InlineImageLoader? = InlineImageLoader(
			budget: budget,
			protocolClasses: [InlineImageTestProtocol.self]
		)
		let isReleased = { [weak loader] in loader == nil }
		var callbacks = 0
		loader?
			.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") { _ in callbacks += 1 }
		try await Eventually
			.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { InlineImageTestProtocol.started(url) }
		loader = nil
		#expect(isReleased())
		try await Eventually
			.until(timeout: .seconds(3), "the inline image loader to reach the expected state") {
				budget.entryCount == 0 && InlineImageTestProtocol.stopped(url)
			}
		#expect(callbacks == 0)
	}

	@Test("Transport and decode failures release reservations before receiver reentry")
	func failureReleasesReservation() async throws {
		for fixture in [InlineImageTestProtocol.Fixture(status: 500), .init(chunk: Data("invalid".utf8))] {
			let url = InlineImageTestProtocol.register(fixture)
			defer { InlineImageTestProtocol.remove(url) }
			let budget = InlineImageBudget(maximumEntries: 1)
			let loader = InlineImageLoader(budget: budget, protocolClasses: [InlineImageTestProtocol.self])
			var failed = false
			loader.load(url: url, route: .system, viewIdentifier: "view", lineNumber: "line", linkIdentifier: "link") {
				if case .failure = $0 {
					failed = true
				}
				#expect(budget.entryCount == 0)
			}
			try await Eventually.until(timeout: .seconds(3), "the inline image loader to reach the expected state") { failed }
			#expect(budget.reservedByteCount == 0)
		}
	}
}
