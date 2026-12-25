// Copyright (c) 2010 - 2018 Codeux Software, LLC & respective contributors.
// SPDX-License-Identifier: BSD-3-Clause

import ConnectionCore
import Foundation

/** What one socket needs to reach one endpoint.

 This is what the application hands the isolated connection host, so it is a
 value: the host cannot reach back into the application's copy. The proxy
 password travels with it by design — the host is the process that has to
 present it — and it goes no further than that XPC connection. */
nonisolated struct ConnectionConfig: Codable, Sendable, Equatable {
	var diagnostics: ConnectionDiagnostics?
	var serverAddress = ""
	var serverPort = ConnectionDefaults.serverPort
	var addressType = ConnectionAddressKind.default
	/// How lines are framed. `connectionPrefersSecuredConnection` decides
	/// between TCP and TLS underneath either one.
	var transport = ConnectionTransport.stream

	var connectionPrefersSecuredConnection = false
	var connectionShouldValidateCertificateChain = true
	/// STS requires system trust with no disabled-validation or user override path.
	var connectionRequiresTrustedCertificate = false
	/// SHA-256 of the one certificate the user has accepted for this server.
	/// A chain that fails with any other leaf is still put to the user.
	var acceptedCertificateFingerprint: Data?
	var cipherSuites = CipherSuiteCollection.system
	/// Whether the user has agreed to suites without forward secrecy for this
	/// server, should it accept no other.
	var allowsLegacyCipherSuites = false
	var identityClientSideCertificate: Data?

	var proxyType = ConnectionProxyKind.none
	var proxyAddress: String?
	var proxyPort = ConnectionDefaults.proxyPort
	var proxyUsername: String?
	/// Sent to the connection host so it can authenticate to the proxy.
	var proxyPassword: String?

	/// Whether the host stays out of App Nap while this connection is open.
	var keepsAppAwake = false

	/// Set together through ``setFloodControl(delayInterval:maximumMessages:)``.
	private(set) var floodControlDelayInterval = ConnectionDefaults.floodControlDelayInterval
	private(set) var floodControlMaximumMessages = ConnectionDefaults.floodControlMaximumMessages

	/// The pacing the connection host writes at. A value outside
	/// ``ConnectionDefaults/floodControlRange`` leaves that setting as it was.
	mutating func setFloodControl(delayInterval: UInt, maximumMessages: UInt) {
		if ConnectionDefaults.floodControlRange.contains(delayInterval) {
			floodControlDelayInterval = delayInterval
		}
		if ConnectionDefaults.floodControlRange.contains(maximumMessages) {
			floodControlMaximumMessages = maximumMessages
		}
	}

	/** Refuses a configuration the host cannot act on.

	 Decoding writes every property directly, so the envelope runs this on what
	 arrived: the host narrows the message count to an `Int`, writes the path
	 into a request line, and dials the ports as they are. */
	func validate() throws(ConnectionConfigError) {
		guard serverPort != 0, proxyPort != 0 else {
			throw .portIsZero
		}
		guard ConnectionDefaults.floodControlRange.contains(floodControlDelayInterval),
		      ConnectionDefaults.floodControlRange.contains(floodControlMaximumMessages)
		else {
			throw .floodControlOutOfRange
		}
		if case let .webSocket(options) = transport {
			guard WebSocketTransportOptions.isValidPath(options.path) else {
				throw .webSocketPathInvalid
			}
			guard options.subprotocols.isEmpty == false,
			      Set(options.subprotocols).count == options.subprotocols.count
			else {
				throw .webSocketOfferInvalid
			}
		}
	}
}

/// Why ``ConnectionConfig/validate()`` refused a configuration.
nonisolated enum ConnectionConfigError: Error {
	case portIsZero
	case floodControlOutOfRange
	case webSocketPathInvalid
	/// The subprotocol offer is empty or names one twice.
	case webSocketOfferInvalid
}
