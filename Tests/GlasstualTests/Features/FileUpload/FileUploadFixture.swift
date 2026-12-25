// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
@testable import IRCProtocol
import Security
import Synchronization
import Testing

/// Sessions as an upload finds them: registered, signed in or not, on a server
/// that takes files.
@MainActor
enum FileUploadFixture {
	static func session(password: String? = "secret", isLoggedIn: Bool = true) -> TestServerSession {
		let session = TestServerSession(
			configDictionary: ["nickname": "me", "username": "me", "usesSASL": true],
			nicknamePassword: password
		)
		session.userNickname = "me"
		session.setConnectionTransportForTesting(.connected)
		if isLoggedIn {
			session.markAsLoggedIn()
		}
		return session
	}

	/// Gives the session a TLS connection to `irc.example.org`.
	static func secure(_ session: TestServerSession, assurance: PeerCertificateAssurance = .validated) async throws {
		var config = ConnectionConfig()
		config.serverAddress = "irc.example.org"
		config.serverPort = 6697
		config.connectionShouldValidateCertificateChain = assurance == .validated
		let connection = Connection(config: config, onSession: session)
		session.socket = connection
		connection.callbackReceiver.didSecureConnection(
			withProtocolType: .TLSv13,
			cipherSuite: .AES_256_GCM_SHA384,
			leafCertificate: Data("certificate".utf8),
			assurance: assurance
		)
		try await Eventually.until("TLS to come up") { connection.isSecured }
	}

	static func receive(_ line: String, on session: TestServerSession) throws {
		let message = try #require(Message(line: ":irc.example.org \(line)", on: session))
		if message.commandNumeric > 0, let numeric = ServerNumeric(rawValue: message.commandNumeric) {
			session.handleAuthenticationTrackingNumeric(numeric, message: message, shouldPrint: false)
		} else {
			session.handleCapabilityOrAuthenticationRequest(message)
		}
	}

	/// Names `mechanism` to the server, as registration does.
	static func exchange(_ session: TestServerSession, with mechanism: String) throws {
		try receive("CAP * LS :sasl=\(mechanism)", on: session)
		try receive("CAP * ACK :sasl", on: session)
	}

	static func signIn(_ session: TestServerSession, with mechanism: String) throws {
		try exchange(session, with: mechanism)
		try receive("AUTHENTICATE +", on: session)
		try receive("900 me me!u@h me :You are now logged in as me", on: session)
		try receive("903 me :SASL authentication successful", on: session)
		try #require(session.sasl.lastAuthenticatedMechanism?.wireName == mechanism)
	}
}

/// A file host in place of the network. Every address has the answers it was
/// given, in order, and records the requests that reached it.
final nonisolated class FileUploadTestProtocol: URLProtocol { // nonisolated: immutable
	struct Answer: Sendable {
		var status = 201
		var headers: [String: String] = [:]
		var redirect: URL?
		var failure: URLError.Code?
		/// Takes the request and never answers it.
		var holds = false

		static func link(_ location: String) -> Self {
			Self(headers: ["Location": location])
		}
	}

	private struct Host: Sendable {
		var answers: [Answer]
		var requests: [URLRequest] = []
		var stopped = 0
	}

	private static let hosts = Mutex<[URL: Host]>([:])

	/// A new address with these answers.
	static func register(_ answers: [Answer]) -> URL {
		let url = URL(string: "https://\(UUID().uuidString.lowercased()).invalid/uploads")!
		hosts.withLock { $0[url] = Host(answers: answers) }
		return url
	}

	static func requests(to url: URL) -> [URLRequest] {
		hosts.withLock { $0[url]?.requests ?? [] }
	}

	static func stopCount(_ url: URL) -> Int {
		hosts.withLock { $0[url]?.stopped ?? 0 }
	}

	override static func canInit(with _: URLRequest) -> Bool {
		true
	}

	override static func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	override func startLoading() {
		let request = request
		let answer = request.url.flatMap { url in
			Self.hosts.withLock { hosts -> Answer? in
				guard var host = hosts[url] else { return nil }
				host.requests.append(request)
				let answer = host.answers.isEmpty ? nil : host.answers.removeFirst()
				hosts[url] = host
				return answer
			}
		}
		guard let url = request.url, let answer else {
			client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
			return
		}
		if answer.holds {
			return
		}
		if let failure = answer.failure {
			client?.urlProtocol(self, didFailWithError: URLError(failure))
			return
		}
		if let redirect = answer.redirect,
		   let moved = HTTPURLResponse(
		   	url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": redirect.absoluteString]
		   )
		{
			var next = request
			next.url = redirect
			client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: moved)
			client?.urlProtocolDidFinishLoading(self)
			return
		}
		if let response = HTTPURLResponse(
			url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers
		) {
			client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		}
		client?.urlProtocolDidFinishLoading(self)
	}

	override func stopLoading() {
		guard let url = request.url else { return }
		Self.hosts.withLock { $0[url]?.stopped += 1 }
	}
}
