// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Testing

/// When an image may be fetched depends on the route its session takes.
@MainActor
@Suite("Inline image route")
struct InlineImageRouteTests {
	private nonisolated static let socks = SessionWebRoute.proxy(.init(kind: .socks5, host: "proxy.example.org", port: 1080))
	private nonisolated static let http = SessionWebRoute.proxy(.init(kind: .httpConnect, host: "proxy.example.org", port: 3128))
	/// A proxy at Tor's own address is still the reader's proxy, not Tor.
	private nonisolated static let socksAtTorAddress = SessionWebRoute.proxy(.init(kind: .socks5, host: "127.0.0.1", port: 9150))

	@Test("Each route decides when an inline image is fetched", arguments: [
		(SessionWebRoute.system, SessionWebRoute.FetchPolicy.automatic),
		(.tor, .automatic),
		(socks, .onRequest),
		(http, .onRequest),
		(socksAtTorAddress, .onRequest),
		(.unavailable, .never),
	])
	func inlineImageFetchDecision(route: SessionWebRoute, policy: SessionWebRoute.FetchPolicy) {
		#expect(route.inlineImageFetch == policy)
	}

	@Test("Each route decides whether a network icon is fetched", arguments: [
		(SessionWebRoute.system, SessionWebRoute.FetchPolicy.automatic),
		(.tor, .automatic),
		(socks, .never),
		(http, .never),
		(socksAtTorAddress, .never),
		(.unavailable, .never),
	])
	func networkIconFetchDecision(route: SessionWebRoute, policy: SessionWebRoute.FetchPolicy) {
		#expect(route.networkIconFetch == policy)
	}
}
