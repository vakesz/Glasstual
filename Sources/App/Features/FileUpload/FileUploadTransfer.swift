// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation
import IRCProtocol

/** Sends one file to a file host.

 The file is streamed from disk over the session's own route. Only the system
 decides whether the host's certificate is trusted; no redirect is followed; and
 the answer's body is never read. */
nonisolated struct FileUploadTransfer: Sendable {
	enum Event: Sendable, Equatable {
		/// How much of the file has been sent, from 0 to 1.
		case progress(Double)
		case finished(URL)
	}

	/// How long nothing may move, in seconds.
	private static let idleTimeout: TimeInterval = 60
	/// How long one file may take, in seconds.
	private static let totalTimeout: TimeInterval = 60 * 60

	private let protocolClasses: [URLProtocol.Type]
	private let torPort: @Sendable () async -> UInt16?

	init(
		protocolClasses: [URLProtocol.Type] = [],
		torPort: @escaping @Sendable () async -> UInt16? = TorListener.acceptingPort
	) {
		self.protocolClasses = protocolClasses
		self.torPort = torPort
	}

	/** Starts sending `file`. The stream ends after ``Event/finished(_:)``, or
	 throws a ``FileUploadError``. Whoever stops listening stops the transfer. */
	func send(
		_ request: FileUploadRequest, file: URL, credential: FileUploadCredential?, route: SessionWebRoute
	) async throws(FileUploadError) -> AsyncThrowingStream<Event, any Error> {
		let proxy: SessionWebRoute.Proxy?
		do {
			proxy = try await route.proxy(torPort: torPort)
		} catch {
			throw .proxyUnavailable
		}

		// Only the newest event matters: an earlier fraction is out of date.
		let (events, continuation) = AsyncThrowingStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(1))
		let session = URLSession(
			configuration: SessionWebRoute.privateConfiguration(
				through: proxy,
				idleTimeout: Self.idleTimeout,
				totalTimeout: Self.totalTimeout,
				protocolClasses: protocolClasses
			),
			delegate: FileUploadTransferDelegate(
				address: request.address, isSignedIn: credential?.headerValue != nil, events: continuation
			),
			delegateQueue: nil
		)
		continuation.onTermination = { _ in session.invalidateAndCancel() }
		session.uploadTask(with: request.urlRequest(credential: credential), fromFile: file).resume()
		return events
	}
}

/// Turns what `URLSession` reports, outside any actor, into events. The first
/// verdict ends the stream, and whatever follows it is dropped.
private final nonisolated class FileUploadTransferDelegate: NSObject, URLSessionDataDelegate { // nonisolated: immutable
	private let address: FileHostAddress
	private let isSignedIn: Bool
	private let events: AsyncThrowingStream<FileUploadTransfer.Event, any Error>.Continuation

	init(
		address: FileHostAddress,
		isSignedIn: Bool,
		events: AsyncThrowingStream<FileUploadTransfer.Event, any Error>.Continuation
	) {
		self.address = address
		self.isSignedIn = isSignedIn
		self.events = events
	}

	func urlSession(
		_: URLSession, task _: URLSessionTask, didSendBodyData _: Int64,
		totalBytesSent: Int64, totalBytesExpectedToSend: Int64
	) {
		guard totalBytesExpectedToSend > 0 else { return }
		events.yield(.progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend))))
	}

	func urlSession(
		_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
		completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
	) {
		do {
			guard let response = response as? HTTPURLResponse else { throw FileUploadError.noUsableLink }
			try events.yield(.finished(FileUploadResponse.link(in: response, from: address, signedIn: isSignedIn)))
			events.finish()
		} catch {
			events.finish(throwing: error)
		}
		completionHandler(.cancel)
	}

	func urlSession(
		_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
		newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
	) {
		events.finish(throwing: FileUploadError.redirected)
		completionHandler(nil)
	}

	/** The system judges the host's certificate, and the route's proxy gets the
	 credential the route has for it. A request for anything else, such as a
	 client certificate, is turned down without asking the keychain. */
	func urlSession(
		_: URLSession, task _: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
		completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
	) {
		let space = challenge.protectionSpace
		if space.authenticationMethod == NSURLAuthenticationMethodServerTrust || space.isProxy() {
			completionHandler(.performDefaultHandling, nil)
		} else {
			completionHandler(.rejectProtectionSpace, nil)
		}
	}

	func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
		events.finish(throwing: error.map(FileUploadError.init(transport:)) ?? .noUsableLink)
	}
}
