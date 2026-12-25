// Copyright (c) 2010 - 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Synchronization

final nonisolated class InlineImageTestProtocol: URLProtocol { // nonisolated: immutable
	struct Fixture: Sendable {
		var status = 200
		var headers = ["Content-Type": "image/gif"]
		var chunk = Data()
		var repetitions = 1
		var hold = false
		/// Answers with a 302 to this address instead of the fixture's body.
		var redirect: URL?
		var started = false
		var startCount = 0
		var stopped = false
	}

	private static let fixtures = Mutex<[URL: Fixture]>([:])

	static func register(_ fixture: Fixture, scheme: String = "https", host: String = "inline-image.invalid") -> URL {
		let url = URL(string: "\(scheme)://\(host)/\(UUID().uuidString)")!
		fixtures.withLock { $0[url] = fixture }
		return url
	}

	/// Gives the next request for `url` another answer. One already under way
	/// keeps the answer it started with.
	static func answer(_ url: URL, with fixture: Fixture) {
		fixtures.withLock { $0[url] = fixture }
	}

	static func remove(_ url: URL) {
		_ = fixtures.withLock { $0.removeValue(forKey: url) }
	}

	static func started(_ url: URL) -> Bool {
		fixtures.withLock { $0[url]?.started == true }
	}

	/// How many requests for `url` reached the stub.
	static func startCount(_ url: URL) -> Int {
		fixtures.withLock { $0[url]?.startCount ?? 0 }
	}

	static func stopped(_ url: URL) -> Bool {
		fixtures.withLock { $0[url]?.stopped == true }
	}

	override static func canInit(with _: URLRequest) -> Bool {
		true
	}

	override static func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	override func startLoading() {
		if let url = request.url {
			Self.fixtures.withLock { $0[url]?.startCount += 1 }
		}
		guard let url = request.url,
		      let fixture = Self.fixtures.withLock({ fixtures in
		      	fixtures[url]?.started = true
		      	return fixtures[url]
		      }),
		      let response = HTTPURLResponse(
		      	url: url,
		      	statusCode: fixture.status,
		      	httpVersion: "HTTP/1.1",
		      	headerFields: fixture.headers
		      )
		else {
			client?.urlProtocol(self, didFailWithError: URLError(.badURL))
			return
		}
		let location = fixture.redirect.map { ["Location": $0.absoluteString] }
		if let redirect = fixture.redirect,
		   let moved = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: location)
		{
			client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: redirect), redirectResponse: moved)
			client?.urlProtocolDidFinishLoading(self)
			return
		}
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		if fixture.hold {
			return
		}
		for _ in 0 ..< fixture.repetitions {
			client?.urlProtocol(self, didLoad: fixture.chunk)
		}
		client?.urlProtocolDidFinishLoading(self)
	}

	override func stopLoading() {
		guard let url = request.url else { return }
		Self.fixtures.withLock { $0[url]?.stopped = true }
	}
}
