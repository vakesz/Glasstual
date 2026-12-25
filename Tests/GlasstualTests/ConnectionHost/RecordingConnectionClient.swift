// Copyright (c) 2026 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
@testable import Glasstual
import Security
import Synchronization

/// Everything the connection host reports back, in the order it sent it.
nonisolated enum ConnectionHostEvent: Sendable {
	struct Security: Sendable {
		var protocolVersion: tls_protocol_version_t
		var cipherSuite: tls_ciphersuite_t
		var leafCertificate: Data?
		var assurance: PeerCertificateAssurance
	}

	case willConnectToProxy(host: String, port: UInt16)
	case didConnect(host: String?)
	case didNegotiate(String?)
	case didSecure(Security)
	case didReceive([Data])
	/// A read the client left unanswered, for a test that answers it itself.
	/// `overlapped` is set when the host delivered it before the previous read
	/// was answered.
	case withheldRead(overlapped: Bool, acknowledge: @Sendable () -> Void)
	case didCloseReadStream
	case didDisconnect(Error?)
	case requestTrust(TrustDecisionHandler)

	var isConnect: Bool {
		if case .didConnect = self {
			true
		} else {
			false
		}
	}

	var isNegotiation: Bool {
		if case .didNegotiate = self {
			true
		} else {
			false
		}
	}

	var isSecured: Bool {
		if case .didSecure = self {
			true
		} else {
			false
		}
	}

	var isTrustRequest: Bool {
		if case .requestTrust = self {
			true
		} else {
			false
		}
	}

	var isDisconnect: Bool {
		if case .didDisconnect = self {
			true
		} else {
			false
		}
	}
}

/** The object NSXPC exports for the host's callbacks.

 It holds nothing but the continuation a test reads, and every callback arrives
 on the NSXPC queue. */
final nonisolated class RecordingConnectionClient: NSObject, RemoteConnectionClientProtocol { // nonisolated: immutable
	private let events: AsyncStream<ConnectionHostEvent>.Continuation
	private let withholdsAcknowledgements: Bool
	/// Whether a read is out and not yet answered.
	private let readOutstanding = Mutex(false)

	init(events: AsyncStream<ConnectionHostEvent>.Continuation, withholdsAcknowledgements: Bool = false) {
		self.events = events
		self.withholdsAcknowledgements = withholdsAcknowledgements

		super.init()
	}

	func willConnect(toProxy proxyHost: String, port proxyPort: UInt16) { // nonisolated: xpc-shim
		events.yield(.willConnectToProxy(host: proxyHost, port: proxyPort))
	}

	func didConnect(toHost host: String?) { // nonisolated: xpc-shim
		events.yield(.didConnect(host: host))
	}

	func didSecureConnection( // nonisolated: xpc-shim
		withProtocolType protocolType: tls_protocol_version_t,
		cipherSuite: tls_ciphersuite_t,
		leafCertificate: Data?,
		assurance: PeerCertificateAssurance
	) {
		events.yield(.didSecure(.init(
			protocolVersion: protocolType,
			cipherSuite: cipherSuite,
			leafCertificate: leafCertificate,
			assurance: assurance
		)))
	}

	func didCloseReadStream() { // nonisolated: xpc-shim
		events.yield(.didCloseReadStream)
	}

	func didDisconnect(withError disconnectError: Error?) { // nonisolated: xpc-shim
		events.yield(.didDisconnect(disconnectError))
	}

	func didReceive(_ lines: [Data], acknowledge: @escaping @Sendable () -> Void) { // nonisolated: xpc-shim
		events.yield(.didReceive(lines))

		guard withholdsAcknowledgements else {
			acknowledge()
			return
		}

		let overlapped = readOutstanding.withLock { outstanding in
			defer { outstanding = true }
			return outstanding
		}
		events.yield(.withheldRead(overlapped: overlapped, acknowledge: { [self] in
			readOutstanding.withLock { $0 = false }
			acknowledge()
		}))
	}

	func requestInsecureCertificateTrust(_ trustBlock: @escaping TrustDecisionHandler) { // nonisolated: xpc-shim
		events.yield(.requestTrust(trustBlock))
	}

	func willSend(_: Data) {} // nonisolated: xpc-shim

	func didSendData() {} // nonisolated: xpc-shim

	func didNegotiateWebSocketSubprotocol(_ subprotocol: String?) { // nonisolated: xpc-shim
		events.yield(.didNegotiate(subprotocol))
	}
}
